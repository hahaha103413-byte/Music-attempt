#import "YTMOnlineMusicModules.h"
#import <CommonCrypto/CommonDigest.h>
#if defined(MUSIC_ATTEMPT_STANDALONE)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#endif

static NSString * const YTMOnlineModulesKey = @"YTMusicUltimateOnlineMusicModules";
static const int64_t YTMManifestByteLimit = 512 * 1024;
static const int64_t YTMAudioByteLimit = 100 * 1024 * 1024;

static NSURL *YTMModuleHTTPSURL(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] > 4096) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:value];
    if (![parts.scheme.lowercaseString isEqualToString:@"https"] || !parts.host.length ||
        parts.user || parts.password || parts.fragment) return nil;
    return parts.URL;
}

typedef void (^YTMModuleDownloadResult)(NSURL *file, NSString *error);

@interface YTMModuleDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic) int64_t byteLimit;
@property (nonatomic, copy) YTMModuleDownloadResult result;
@end

@implementation YTMModuleDownload

- (void)finishWithFile:(NSURL *)file error:(NSString *)error {
    YTMModuleDownloadResult result = self.result;
    self.result = nil;
    if (result) result(file, error);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(YTMModuleHTTPSURL(request.URL.absoluteString) ? request : nil);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
 didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)total
 totalBytesExpectedToWrite:(int64_t)expected {
    if (total > self.byteLimit || expected > self.byteLimit) {
        [task cancel];
        [self finishWithFile:nil error:@"The download exceeds the size limit."];
    }
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
 didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode != 200 ||
        !YTMModuleHTTPSURL(response.URL.absoluteString)) {
        [self finishWithFile:nil error:@"The server did not return a successful HTTPS download."];
        return;
    }

    NSNumber *size = nil;
    [location getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (size.longLongValue <= 0 || size.longLongValue > self.byteLimit) {
        [self finishWithFile:nil error:@"The download is empty or exceeds the size limit."];
        return;
    }
    [self finishWithFile:location error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [self finishWithFile:nil error:error.localizedDescription ?: @"The download could not be completed."];
    [session finishTasksAndInvalidate];
}

@end

// The temporary download URL is valid only during the callback.
static NSURLSessionDownloadTask *YTMStartModuleDownload(NSURL *url, int64_t limit, YTMModuleDownloadResult result) {
    YTMModuleDownload *delegate = [[YTMModuleDownload alloc] init];
    delegate.byteLimit = limit;
    delegate.result = result;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.timeoutIntervalForRequest = 30;
    config.timeoutIntervalForResource = 180;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:delegate delegateQueue:nil];
    NSURLSessionDownloadTask *task = [session downloadTaskWithURL:url];
    [task resume];
    return task;
}

static NSString *YTMModuleText(id value, NSUInteger limit) {
    if (![value isKindOfClass:NSString.class] || [value length] > limit) return nil;
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSString *YTMEightSpineName(NSString *provider) {
    if ([provider isEqualToString:@"cerberus"]) return @"Cerberus";
    if ([provider isEqualToString:@"qobuz"]) return @"Qobuz (Squid.wtf)";
    return nil;
}

static NSString *YTMEightSpineProvider(NSData *data) {
    if (!data) return nil;
    NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"\uFEFF"]) text = [[text substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"export const CERBERUS_MODULE_CODE = `"] &&
        ([text containsString:@"id: 'cerberus'"] || [text containsString:@"id: \"cerberus\""])) return @"cerberus";
    if ([text hasPrefix:@"export const QOBUZ_MODULE_CODE = `"] &&
        ([text containsString:@"id: 'qobuz'"] || [text containsString:@"id: \"qobuz\""])) return @"qobuz";
    return nil;
}

static BOOL YTMIsEightSpineDirectory(NSURL *url) {
    return [url.host.lowercaseString isEqualToString:@"8spine-modules.pages.dev"] &&
        [@[@"", @"/", @"/module-source.json", @"/dist/module-source.json"] containsObject:url.path ?: @""];
}

static NSDictionary *YTMDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static NSURL *YTMEightSpineRequestURL(NSString *provider, NSString *value, BOOL search) {
    BOOL qobuz = [provider isEqualToString:@"qobuz"];
    NSString *base = qobuz ? @"https://qobuz.squid.wtf/api" : @"https://tidal.squid.wtf";
    NSString *path = qobuz ? (search ? @"/get-music" : @"/download-music") : (search ? @"/search/" : @"/track/");
    NSURLComponents *components = [NSURLComponents componentsWithString:[base stringByAppendingString:path]];
    NSString *key = qobuz ? (search ? @"q" : @"track_id") : (search ? @"s" : @"id");
    NSString *secondKey = search ? (qobuz ? @"offset" : @"limit") : @"quality";
    NSString *secondValue = search ? (qobuz ? @"0" : @"25") : (qobuz ? @"5" : @"HIGH");
    components.queryItems = @[[NSURLQueryItem queryItemWithName:key value:value],
                              [NSURLQueryItem queryItemWithName:secondKey value:secondValue]];
    components.percentEncodedQuery = [components.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    return components.URL;
}

static NSArray<NSDictionary *> *YTMEightSpineSearchResults(NSString *provider, NSDictionary *response) {
    NSDictionary *data = YTMDictionary(response[@"data"]);
    BOOL qobuz = [provider isEqualToString:@"qobuz"];
    NSDictionary *tracks = qobuz ? YTMDictionary(data[@"tracks"]) : data;
    NSArray *items = tracks[@"items"];
    if (![items isKindOfClass:NSArray.class]) return nil;

    NSMutableArray *result = [NSMutableArray array];
    for (id entry in items) {
        if (result.count == 50) break;
        NSDictionary *item = YTMDictionary(entry);
        id rawID = item[@"id"];
        NSString *trackID = [rawID isKindOfClass:NSNumber.class] ? [rawID stringValue] : YTMModuleText(rawID, 20);
        NSString *title = YTMModuleText(item[@"title"], 200);
        if (!trackID.length || trackID.length > 20 ||
            [trackID rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound ||
            !title.length) continue;
        NSDictionary *artist = YTMDictionary(item[qobuz ? @"performer" : @"artist"]);
        if (!artist && [item[@"artists"] isKindOfClass:NSArray.class]) {
            artist = YTMDictionary([item[@"artists"] firstObject]);
        }
        [result addObject:@{ @"id": trackID, @"title": title, @"artist": YTMModuleText(artist[@"name"], 200) ?: @"" }];
    }
    return result;
}

static NSDictionary *YTMEightSpineResolve(NSString *provider, NSDictionary *track, NSDictionary *response) {
    NSDictionary *data = YTMDictionary(response[@"data"]);
    NSURL *url = nil;
    NSString *format = nil;
    if ([provider isEqualToString:@"qobuz"]) {
        if (![response[@"success"] isEqual:@YES]) return nil;
        url = YTMModuleHTTPSURL(data[@"url"]);
        format = @"mp3";
    } else {
        NSString *encoded = YTMModuleText(data[@"manifest"], 131072);
        if (!encoded.length) return nil;
        NSData *decoded = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if (!decoded) return nil;
        NSDictionary *manifest = YTMDictionary([NSJSONSerialization JSONObjectWithData:decoded options:0 error:nil]);
        NSString *encryption = YTMModuleText(manifest[@"encryptionType"], 16) ?: @"NONE";
        if ([encryption caseInsensitiveCompare:@"NONE"] != NSOrderedSame ||
            ![YTMModuleText(manifest[@"mimeType"], 30).lowercaseString isEqualToString:@"audio/mp4"]) return nil;
        NSArray *urls = [manifest[@"urls"] isKindOfClass:NSArray.class] ? manifest[@"urls"] : nil;
        url = YTMModuleHTTPSURL(urls.firstObject);
        format = @"m4a";
    }
    if (!url) return nil;
    return @{ @"title": track[@"title"], @"artist": track[@"artist"], @"url": url, @"format": format };
}

static NSDictionary *YTMParseModule(NSData *data) {
    NSString *provider = YTMEightSpineProvider(data);
    if (provider) return @{ @"name": YTMEightSpineName(provider), @"provider": provider, @"tracks": @[] };
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:NSDictionary.class] || ![json[@"version"] isEqual:@1]) return nil;
    NSString *name = YTMModuleText(json[@"name"], 80);
    NSArray *entries = json[@"tracks"];
    if (!name.length || ![entries isKindOfClass:NSArray.class] || entries.count > 1000) return nil;

    NSMutableArray *tracks = [NSMutableArray array];
    for (id entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class]) return nil;
        NSURL *url = YTMModuleHTTPSURL(entry[@"url"]);
        NSString *title = YTMModuleText(entry[@"title"], 200);
        NSString *artist = YTMModuleText(entry[@"artist"], 200) ?: @"";
        NSString *format = YTMModuleText(entry[@"format"], 3).lowercaseString ?: url.pathExtension.lowercaseString;
        if (!url || !title.length || ![@[@"mp3", @"m4a"] containsObject:format]) return nil;
        [tracks addObject:@{ @"title": title, @"artist": artist, @"url": url, @"format": format }];
    }
    return @{ @"name": name, @"tracks": [tracks copy] };
}

typedef void (^YTMModuleCatalogResult)(NSDictionary *catalog, NSString *error);

static NSURLSessionDownloadTask *YTMFetchModule(NSURL *url, YTMModuleCatalogResult result) {
    return YTMStartModuleDownload(url, YTMManifestByteLimit, ^(NSURL *file, NSString *error) {
        NSDictionary *catalog = file ? YTMParseModule([NSData dataWithContentsOfURL:file]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *invalid = [url.pathExtension.lowercaseString isEqualToString:@"8spine"]
                ? @"Only the Cerberus and Qobuz 8Spine adapters are currently available."
                : @"The module link must return a valid version 1 music catalog.";
            result(catalog, catalog ? nil : (error ?: invalid));
        });
    });
}

static NSURLSessionDownloadTask *YTMFetchEightSpineJSON(NSURL *url, YTMModuleCatalogResult result) {
    return YTMStartModuleDownload(url, YTMManifestByteLimit, ^(NSURL *file, NSString *error) {
        NSData *bytes = file ? [NSData dataWithContentsOfURL:file] : nil;
        NSDictionary *json = bytes ? YTMDictionary([NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ result(json, error ?: (json ? nil : @"Invalid response from the provider.")); });
    });
}

static NSArray<NSDictionary *> *YTMOnlineModuleRecords(void) {
    return [NSUserDefaults.standardUserDefaults arrayForKey:YTMOnlineModulesKey] ?: @[];
}

static NSURL *YTMModuleLocation(NSString *identity) {
    if (![identity hasPrefix:@"local:"]) return YTMModuleHTTPSURL(identity);
    NSString *digest = [identity substringFromIndex:6];
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    if (digest.length != 64 || [digest rangeOfCharacterFromSet:hex.invertedSet].location != NSNotFound) return nil;

    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"MusicAttemptModules" isDirectory:YES] URLByAppendingPathComponent:digest];
}

static BOOL YTMRegisterModule(NSDictionary *catalog, NSString *identity) {
    NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
    NSUInteger index = [records indexOfObjectPassingTest:^BOOL(NSDictionary *record, NSUInteger idx, BOOL *stop) {
        return [record[@"link"] isEqualToString:identity];
    }];
    NSDictionary *record = @{ @"name": catalog[@"name"], @"link": identity, @"provider": catalog[@"provider"] ?: @"" };
    if (index != NSNotFound) records[index] = record;
    else if (records.count < 30) [records addObject:record];
    else return NO;
    [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
    return YES;
}

typedef void (^YTMModuleFileResult)(NSString *name, NSString *error);

static void YTMInstallModuleFile(NSURL *file, YTMModuleFileResult completion) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [file startAccessingSecurityScopedResource];
        NSError *readError = nil;
        NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:file error:&readError];
        NSData *data = [handle readDataUpToLength:(NSUInteger)YTMManifestByteLimit + 1 error:&readError];
        [handle closeFile];
        if (scoped) [file stopAccessingSecurityScopedResource];
        NSDictionary *catalog = data.length > 0 && data.length <= YTMManifestByteLimit ? YTMParseModule(data) : nil;
        if (!catalog) {
            NSString *error = readError.localizedDescription ?: @"Choose a valid JSON, Cerberus, or Qobuz module file up to 512 KiB.";
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }

        unsigned char hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
        NSMutableString *identity = [NSMutableString stringWithString:@"local:"];
        for (NSUInteger i = 0; i < sizeof(hash); i++) [identity appendFormat:@"%02x", hash[i]];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSURL *destination = YTMModuleLocation(identity);
            NSFileManager *manager = NSFileManager.defaultManager;
            BOOL exists = [manager fileExistsAtPath:destination.path];
            NSError *error = nil;
            if (!exists && (![manager createDirectoryAtURL:destination.URLByDeletingLastPathComponent
                                withIntermediateDirectories:YES attributes:nil error:&error] ||
                            ![data writeToURL:destination options:NSDataWritingAtomic error:&error])) {
                completion(nil, error.localizedDescription ?: @"Couldn't save the module file.");
                return;
            }
            if (!YTMRegisterModule(catalog, identity)) {
                if (!exists) [manager removeItemAtURL:destination error:nil];
                completion(nil, @"Remove a module before installing another.");
                return;
            }
            completion(catalog[@"name"], nil);
        });
    });
}

@interface YTMModuleDocumentPicker : UIDocumentPickerViewController <UIDocumentPickerDelegate>
@property (nonatomic, copy) YTMModuleFileResult result;
@end

@implementation YTMModuleDocumentPicker

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    YTMModuleFileResult result = self.result;
    self.result = nil;
    NSURL *file = urls.firstObject;
    if (!file || !result) return;
    void (^install)(void) = ^{ YTMInstallModuleFile(file, result); };
    if (self.presentingViewController) [self dismissViewControllerAnimated:YES completion:install];
    else install();
}

@end

UIViewController *YTMModuleFilePicker(void (^completion)(NSString *name, NSString *error)) {
#if defined(MUSIC_ATTEMPT_STANDALONE)
    YTMModuleDocumentPicker *picker = [[YTMModuleDocumentPicker alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
#else
    YTMModuleDocumentPicker *picker = [[YTMModuleDocumentPicker alloc] initWithDocumentTypes:@[@"public.data"] inMode:UIDocumentPickerModeImport];
#endif
    picker.delegate = picker;
    picker.result = completion;
    return picker;
}

void YTMInstallOnlineMusicModule(NSString *link, void (^completion)(NSString *name, NSString *error)) {
    NSURL *url = YTMModuleHTTPSURL([link stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    if (!url) {
        completion(nil, @"Enter an HTTPS link to a music module JSON file.");
        return;
    }
    if (YTMIsEightSpineDirectory(url)) {
        NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
        [records filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *record, NSDictionary *bindings) {
            NSString *provider = record[@"provider"];
            NSString *link = [NSString stringWithFormat:@"https://raw.githubusercontent.com/Jawsh777/8spine-modules/99dda6b2a57e6c076705802b2d595f97b05dbe0f/dist/%@.8spine", provider];
            return ![record[@"link"] isEqualToString:link];
        }]];
        if (records.count > 28) {
            completion(nil, @"Remove two modules before adding the 8Spine directory.");
            return;
        }
        for (NSString *provider in @[@"cerberus", @"qobuz"]) {
            NSString *link = [NSString stringWithFormat:@"https://raw.githubusercontent.com/Jawsh777/8spine-modules/99dda6b2a57e6c076705802b2d595f97b05dbe0f/dist/%@.8spine", provider];
            [records addObject:@{ @"name": YTMEightSpineName(provider), @"link": link, @"provider": provider }];
        }
        [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
        completion(@"Cerberus and Qobuz", nil);
        return;
    }
    YTMFetchModule(url, ^(NSDictionary *catalog, NSString *error) {
        if (!catalog) {
            completion(nil, error);
            return;
        }
        if (!YTMRegisterModule(catalog, url.absoluteString)) {
            completion(nil, @"Remove a module before installing another.");
            return;
        }
        completion(catalog[@"name"], nil);
    });
}

static NSURL *YTMOnlineTrackStagingDirectory(void) {
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"YTMusicUltimateOnlineTracks"]
                    isDirectory:YES];
}

void YTMRemoveStagedOnlineTracks(NSArray<NSURL *> *files) {
    NSString *root = YTMOnlineTrackStagingDirectory().path.stringByStandardizingPath;
    for (NSURL *file in files) {
        NSURL *folder = file.URLByDeletingLastPathComponent;
        if (file.isFileURL && [folder.URLByDeletingLastPathComponent.path.stringByStandardizingPath isEqualToString:root]) {
            [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        }
    }
}

static NSURL *YTMStageModuleTrack(NSURL *location, NSDictionary *track, NSString **error) {
    NSString *title = track[@"title"];
    NSString *artist = track[@"artist"];
    NSString *name = artist.length ? [NSString stringWithFormat:@"%@ - %@", artist, title] : title;
    NSCharacterSet *forbidden = [NSCharacterSet characterSetWithCharactersInString:@"/\\:\r\n\t"];
    name = [[name componentsSeparatedByCharactersInSet:forbidden] componentsJoinedByString:@" "];
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@". "]];
    if ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 160) {
        name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, MIN(name.length, 38))]];
    }
    if (!name.length || [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 160) name = @"Online track";

    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *directory = [YTMOnlineTrackStagingDirectory() URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *fileError = nil;
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&fileError]) {
        *error = fileError.localizedDescription;
        return nil;
    }

    NSURL *destination = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:track[@"format"]]];
    if (![manager moveItemAtURL:location toURL:destination error:&fileError]) {
        [manager removeItemAtURL:directory error:nil];
        *error = fileError.localizedDescription;
        return nil;
    }
    return destination;
}

@interface YTMOnlineCatalogController : UITableViewController <UISearchResultsUpdating, UISearchBarDelegate>
@property (nonatomic, strong) NSURL *link;
@property (nonatomic, copy) NSString *identity;
@property (nonatomic, copy) NSString *provider;
@property (nonatomic, copy) YTMMusicSourceSelection selection;
@property (nonatomic, copy) NSArray<NSDictionary *> *tracks;
@property (nonatomic, copy) NSArray<NSDictionary *> *visibleTracks;
@property (nonatomic, strong) NSURLSessionDownloadTask *request;
@end

@implementation YTMOnlineCatalogController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                       target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Options" style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(showModuleOptions:)];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchResultsUpdater = self;
    search.searchBar.delegate = self;
    search.searchBar.placeholder = @"Search this module";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    self.navigationController.modalInPresentation = YES;
    if (self.provider.length) [self setStatus:@"Search for a track or artist."];
    else [self loadCatalog];
}

- (void)dealloc {
    [self.request cancel];
}

- (void)setStatus:(NSString *)status {
    UILabel *label = [[UILabel alloc] init];
    label.text = status;
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    self.tableView.backgroundView = status.length ? label : nil;
}

- (void)loadCatalog {
    if (self.link.isFileURL) {
        NSData *bytes = [NSData dataWithContentsOfURL:self.link];
        NSDictionary *catalog = bytes.length <= YTMManifestByteLimit ? YTMParseModule(bytes) : nil;
        if (!catalog) {
            [self setStatus:@"Couldn't read the installed module file."];
            return;
        }
        self.tracks = catalog[@"tracks"];
        [self updateSearchResultsForSearchController:self.navigationItem.searchController];
        return;
    }
    [self setStatus:@"Loading module…"];
    __weak typeof(self) weakSelf = self;
    self.request = YTMFetchModule(self.link, ^(NSDictionary *catalog, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.request) return;
        self.request = nil;
        if (!catalog) {
            [self setStatus:error];
            return;
        }
        self.title = catalog[@"name"];
        self.tracks = catalog[@"tracks"];
        [self updateSearchResultsForSearchController:self.navigationItem.searchController];
    });
}

- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    if (self.provider.length || !self.tracks) return;
    NSString *query = [search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.visibleTracks = query.length ? [self.tracks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
        ^BOOL(NSDictionary *track, NSDictionary *bindings) {
            return [track[@"title"] localizedCaseInsensitiveContainsString:query] ||
                   [track[@"artist"] localizedCaseInsensitiveContainsString:query];
        }]] : self.tracks;
    [self setStatus:self.visibleTracks.count ? nil : @"No tracks found."];
    [self.tableView reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    if (!self.provider.length || self.request) return;
    NSString *query = YTMModuleText(searchBar.text, 200);
    if (!query.length) return;
    [searchBar resignFirstResponder];
    self.visibleTracks = @[];
    [self.tableView reloadData];
    [self setStatus:@"Searching…"];
    __weak typeof(self) weakSelf = self;
    self.request = YTMFetchEightSpineJSON(YTMEightSpineRequestURL(self.provider, query, YES), ^(NSDictionary *json, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.request) return;
        self.request = nil;
        self.visibleTracks = json ? YTMEightSpineSearchResults(self.provider, json) : nil;
        [self setStatus:self.visibleTracks.count ? nil : (error ?: (self.visibleTracks ? @"No tracks found." : @"Invalid search results."))];
        [self.tableView reloadData];
    });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleTracks.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Track"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Track"];
    NSDictionary *track = self.visibleTracks[indexPath.row];
    cell.textLabel.text = track[@"title"];
    cell.detailTextLabel.text = [track[@"artist"] length] ? track[@"artist"] : [track[@"format"] uppercaseString];
    cell.imageView.image = [UIImage systemImageNamed:@"arrow.down.circle"];
    cell.accessibilityHint = @"Imports this track into Downloads";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.request || indexPath.row >= self.visibleTracks.count) return;

    NSDictionary *track = self.visibleTracks[indexPath.row];
    if (!self.provider.length) {
        [self downloadTrack:track];
        return;
    }

    self.navigationItem.prompt = @"Resolving track…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    self.request = YTMFetchEightSpineJSON(YTMEightSpineRequestURL(self.provider, track[@"id"], NO), ^(NSDictionary *json, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.request) return;
        self.request = nil;
        NSDictionary *resolved = json ? YTMEightSpineResolve(self.provider, track, json) : nil;
        if (resolved) [self downloadTrack:resolved];
        else [self showDownloadError:error ?: @"The provider did not return a direct, unprotected audio file."];
    });
}

- (void)downloadTrack:(NSDictionary *)track {
    self.navigationItem.prompt = @"Downloading track…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    self.request = YTMStartModuleDownload(track[@"url"], YTMAudioByteLimit, ^(NSURL *file, NSString *error) {
        NSURL *staged = file ? YTMStageModuleTrack(file, track, &error) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.request) {
                if (staged) YTMRemoveStagedOnlineTracks(@[staged]);
                return;
            }
            self.request = nil;
            self.navigationItem.prompt = nil;
            self.navigationItem.rightBarButtonItem.enabled = YES;
            if (staged) {
                [self finishSelection:@[staged]];
                return;
            }
            [self showDownloadError:error ?: @"Unable to save this track."];
        });
    });
}

- (void)showDownloadError:(NSString *)error {
    self.navigationItem.prompt = nil;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Download failed"
                                                                    message:error
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    UIViewController *presenter = self.navigationItem.searchController.isActive ? self.navigationItem.searchController : self;
    [presenter presentViewController:alert animated:YES completion:nil];
}

- (void)finishSelection:(NSArray<NSURL *> *)files {
    YTMMusicSourceSelection selection = self.selection;
    self.selection = nil;
    void (^finish)(void) = ^{
        if (selection) selection(files);
        else YTMRemoveStagedOnlineTracks(files);
    };
    UIViewController *presenter = self.navigationController.presentingViewController;
    if (presenter) [presenter dismissViewControllerAnimated:YES completion:finish];
    else finish();
}

- (void)close {
    NSURLSessionDownloadTask *task = self.request;
    self.request = nil;
    [task cancel];
    [self finishSelection:@[]];
}

- (void)showModuleOptions:(UIBarButtonItem *)sender {
    if (self.request) return;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:self.title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Save Module File" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self exportModuleFile];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Remove module" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self confirmRemoval];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem = sender;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)exportModuleFile {
    if (self.link.isFileURL) {
        [self shareModuleData:[NSData dataWithContentsOfURL:self.link]];
        return;
    }

    self.navigationItem.prompt = @"Preparing module file…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    self.request = YTMStartModuleDownload(self.link, YTMManifestByteLimit, ^(NSURL *file, NSString *error) {
        NSData *data = file ? [NSData dataWithContentsOfURL:file] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.request) return;
            self.request = nil;
            self.navigationItem.prompt = nil;
            self.navigationItem.rightBarButtonItem.enabled = YES;
            if (data) [self shareModuleData:data];
            else [self showDownloadError:error ?: @"Couldn't retrieve the module file."];
        });
    });
}

- (void)shareModuleData:(NSData *)data {
    NSDictionary *catalog = data.length <= YTMManifestByteLimit ? YTMParseModule(data) : nil;
    if (!catalog) {
        [self showDownloadError:@"Couldn't export a valid module file."];
        return;
    }

    NSCharacterSet *unsafe = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-"] invertedSet];
    NSString *name = [[catalog[@"name"] componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" _-"]];
    NSString *extension = [catalog[@"provider"] length] ? @"8spine" : @"json";
    NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *file = [folder URLByAppendingPathComponent:[(name.length ? name : @"music-module") stringByAppendingPathExtension:extension]];
    NSError *error = nil;
    NSFileManager *manager = NSFileManager.defaultManager;
    if (![manager createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:&error] ||
        ![data writeToURL:file options:NSDataWritingAtomic error:&error]) {
        [manager removeItemAtURL:folder error:nil];
        [self showDownloadError:error.localizedDescription ?: @"Couldn't prepare the module file."];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    share.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *shareError) {
        [manager removeItemAtURL:folder error:nil];
    };
    [self presentViewController:share animated:YES completion:nil];
}

- (void)confirmRemoval {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Remove this module?"
                                                                    message:@"Tracks you already imported will stay in Downloads."
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
        [records filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *record, NSDictionary *bindings) {
            return ![record[@"link"] isEqualToString:self.identity];
        }]];
        [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
        if (self.link.isFileURL) [NSFileManager.defaultManager removeItemAtURL:self.link error:nil];
        [self close];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

@interface YTMOnlineMusicSource : NSObject <YTMMusicSource>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSURL *link;
@property (nonatomic, copy) NSString *identity;
@property (nonatomic, copy) NSString *provider;
@end

@implementation YTMOnlineMusicSource

- (UIViewController *)makePickerWithSelection:(YTMMusicSourceSelection)selection {
    YTMOnlineCatalogController *catalog = [[YTMOnlineCatalogController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    catalog.title = self.title;
    catalog.link = self.link;
    catalog.identity = self.identity;
    catalog.provider = self.provider;
    catalog.selection = selection;
    return [[UINavigationController alloc] initWithRootViewController:catalog];
}

@end

NSArray<id<YTMMusicSource>> *YTMInstalledOnlineMusicSources(void) {
    NSMutableArray *sources = [NSMutableArray array];
    for (NSDictionary *record in YTMOnlineModuleRecords()) {
        if (![record isKindOfClass:NSDictionary.class]) continue;
        NSString *identity = YTMModuleText(record[@"link"], 4096);
        NSURL *link = YTMModuleLocation(identity);
        NSString *title = YTMModuleText(record[@"name"], 80);
        if (!link || !title.length) continue;
        YTMOnlineMusicSource *source = [[YTMOnlineMusicSource alloc] init];
        source.title = title;
        source.link = link;
        source.identity = identity;
        source.provider = YTMEightSpineName(record[@"provider"]) ? record[@"provider"] : @"";
        [sources addObject:source];
    }
    return sources;
}
