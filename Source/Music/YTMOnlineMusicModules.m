#import "YTMOnlineMusicModules.h"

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

static NSDictionary *YTMParseModule(NSData *data) {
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
            result(catalog, catalog ? nil : (error ?: @"The module link must return a valid version 1 music catalog."));
        });
    });
}

static NSArray<NSDictionary *> *YTMOnlineModuleRecords(void) {
    return [NSUserDefaults.standardUserDefaults arrayForKey:YTMOnlineModulesKey] ?: @[];
}

void YTMInstallOnlineMusicModule(NSString *link, void (^completion)(NSString *name, NSString *error)) {
    NSURL *url = YTMModuleHTTPSURL([link stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    if (!url) {
        completion(nil, @"Enter an HTTPS link to a music module JSON file.");
        return;
    }
    YTMFetchModule(url, ^(NSDictionary *catalog, NSString *error) {
        if (!catalog) {
            completion(nil, error);
            return;
        }
        NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
        NSUInteger index = [records indexOfObjectPassingTest:^BOOL(NSDictionary *record, NSUInteger idx, BOOL *stop) {
            return [record[@"link"] isEqualToString:url.absoluteString];
        }];
        NSDictionary *record = @{ @"name": catalog[@"name"], @"link": url.absoluteString };
        if (index != NSNotFound) {
            records[index] = record;
        } else if (records.count < 30) {
            [records addObject:record];
        } else {
            completion(nil, @"Remove an installed module before adding another.");
            return;
        }
        [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
        completion(record[@"name"], nil);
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

@interface YTMOnlineCatalogController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) NSURL *link;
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
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Remove" style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(confirmRemoval)];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchResultsUpdater = self;
    search.searchBar.placeholder = @"Search this module";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    self.navigationController.modalInPresentation = YES;
    [self loadCatalog];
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
    if (!self.tracks) return;
    NSString *query = [search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.visibleTracks = query.length ? [self.tracks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
        ^BOOL(NSDictionary *track, NSDictionary *bindings) {
            return [track[@"title"] localizedCaseInsensitiveContainsString:query] ||
                   [track[@"artist"] localizedCaseInsensitiveContainsString:query];
        }]] : self.tracks;
    [self setStatus:self.visibleTracks.count ? nil : @"No tracks found."];
    [self.tableView reloadData];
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
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Download failed"
                                                                          message:error ?: @"Unable to save this track."
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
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

- (void)confirmRemoval {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Remove this module?"
                                                                    message:@"Tracks you already imported will stay in Downloads."
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
        [records filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *record, NSDictionary *bindings) {
            return ![record[@"link"] isEqualToString:self.link.absoluteString];
        }]];
        [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
        [self close];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

@interface YTMOnlineMusicSource : NSObject <YTMMusicSource>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSURL *link;
@end

@implementation YTMOnlineMusicSource

- (UIViewController *)makePickerWithSelection:(YTMMusicSourceSelection)selection {
    YTMOnlineCatalogController *catalog = [[YTMOnlineCatalogController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    catalog.title = self.title;
    catalog.link = self.link;
    catalog.selection = selection;
    return [[UINavigationController alloc] initWithRootViewController:catalog];
}

@end

NSArray<id<YTMMusicSource>> *YTMInstalledOnlineMusicSources(void) {
    NSMutableArray *sources = [NSMutableArray array];
    for (NSDictionary *record in YTMOnlineModuleRecords()) {
        if (![record isKindOfClass:NSDictionary.class]) continue;
        NSURL *link = YTMModuleHTTPSURL(record[@"link"]);
        NSString *title = YTMModuleText(record[@"name"], 80);
        if (!link || !title.length) continue;
        YTMOnlineMusicSource *source = [[YTMOnlineMusicSource alloc] init];
        source.title = title;
        source.link = link;
        [sources addObject:source];
    }
    return sources;
}
