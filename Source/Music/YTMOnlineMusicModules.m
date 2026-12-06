#import "YTMOnlineMusicModules.h"
#import "YTMSpineRuntime.h"
#import "../Player/YTMOfflinePlayerManager.h"
#import "../Utils/YTMDownloadMetadata.h"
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

typedef void (^YTMModuleDownloadResult)(NSURL *file, NSURL *resolvedURL, NSString *error);

@interface YTMModuleDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic) int64_t byteLimit;
@property (nonatomic, copy) YTMModuleDownloadResult result;
@end

@implementation YTMModuleDownload

- (void)finishWithFile:(NSURL *)file resolvedURL:(NSURL *)resolvedURL error:(NSString *)error {
    YTMModuleDownloadResult result = self.result;
    self.result = nil;
    if (result) result(file, resolvedURL, error);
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
        [self finishWithFile:nil resolvedURL:nil error:@"The download exceeds the size limit."];
    }
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
 didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (![response isKindOfClass:NSHTTPURLResponse.class] || !YTMModuleHTTPSURL(response.URL.absoluteString)) {
        [self finishWithFile:nil resolvedURL:nil error:@"The server did not return a successful HTTPS download."];
        return;
    }
    if (response.statusCode != 200) {
        [self finishWithFile:nil resolvedURL:nil error:[NSString stringWithFormat:@"The download server returned HTTP %ld.", (long)response.statusCode]];
        return;
    }

    NSNumber *size = nil;
    [location getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (size.longLongValue <= 0 || size.longLongValue > self.byteLimit) {
        [self finishWithFile:nil resolvedURL:nil error:@"The download is empty or exceeds the size limit."];
        return;
    }
    [self finishWithFile:location resolvedURL:response.URL error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSString *message = @"The download could not be completed.";
    if ([error.domain isEqualToString:NSURLErrorDomain]) {
        if (error.code == NSURLErrorTimedOut) message = @"The download server took too long to respond.";
        else if (error.code == NSURLErrorNotConnectedToInternet) message = @"The device is offline.";
        else if (error.code == NSURLErrorCannotFindHost || error.code == NSURLErrorDNSLookupFailed) message = @"The download server's address could not be found.";
    }
    [self finishWithFile:nil resolvedURL:nil error:message];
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
    if ([provider isEqualToString:@"torbox"]) return @"Torrentio Music (TorBox)";
    if ([provider isEqualToString:@"8spine-script"]) return @"8Spine module";
    return nil;
}

static NSString *YTMEightSpineSource(NSData *data) {
    if (!data.length || data.length > YTMManifestByteLimit) return nil;
    NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"\uFEFF"]) text = [[text substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *pattern = @"(?s)^export\\s+const\\s+[\\w$]+\\s*=\\s*`.+`\\s*;?\\s*$";
    return text && [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound ? text : nil;
}

static NSString *YTMEightSpineProvider(NSString *source) {
    if (!source) return nil;
    NSDictionary *known = @{@"cerberus": @"cerberus", @"qobuz": @"qobuz", @"music-torrent-search": @"torbox"};
    for (NSString *identifier in known) {
        NSString *pattern = [NSString stringWithFormat:@"\\bid\\s*:\\s*['\"]%@['\"]", identifier];
        if ([source rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound) return known[identifier];
    }
    return @"8spine-script";
}

static BOOL YTMIsEightSpineDirectory(NSURL *url) {
    return [url.host.lowercaseString isEqualToString:@"8spine-modules.pages.dev"] &&
        [@[@"", @"/", @"/module-source.json", @"/dist/module-source.json"] containsObject:url.path ?: @""];
}

static NSString *YTMEightSpineSnapshotLink(NSString *provider) {
    return [NSString stringWithFormat:@"https://raw.githubusercontent.com/Jawsh777/8spine-modules/99dda6b2a57e6c076705802b2d595f97b05dbe0f/dist/%@.8spine", provider];
}

static NSArray<NSDictionary *> *YTMParseEightSpineDirectory(NSData *data, NSURL *index) {
    if (!data) return @[];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return @[];
    NSMutableDictionary<NSString *, NSDictionary *> *entries = [NSMutableDictionary dictionary];
    for (NSString *key in root) {
        id group = root[key];
        if (![key hasPrefix:@"category:"] || ![group isKindOfClass:NSArray.class]) continue;
        for (id entry in group) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            NSString *type = YTMModuleText(entry[@"type"], 20);
            if (entry[@"type"] && ![type.uppercaseString isEqualToString:@"MODULE"]) continue;
            NSString *name = YTMModuleText(entry[@"name"], 80);
            NSString *path = YTMModuleText(entry[@"download"] ?: entry[@"file"], 4096);
            if (!name.length || !path.length) continue;
            NSURL *url = YTMModuleHTTPSURL([NSURL URLWithString:path relativeToURL:index].absoluteString);
            if (![url.pathExtension.lowercaseString isEqualToString:@"8spine"]) continue;
            NSString *identifier = YTMModuleText(entry[@"id"], 100);
            NSString *provider = @"8spine-script";
            if ([@[@"cerberus", @"qobuz"] containsObject:identifier ?: @""]) provider = identifier;
            if ([identifier isEqualToString:@"music-torrent-search"]) provider = @"torbox";
            entries[url.absoluteString] = @{@"link": url.absoluteString, @"name": name, @"provider": provider};
        }
    }
    return [entries.allValues sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
}

static void YTMFetchEightSpineDirectory(NSArray<NSURL *> *indexes, void (^completion)(NSArray<NSDictionary *> *entries)) {
    NSURL *index = indexes.firstObject;
    if (!index) {
        NSMutableArray *snapshot = [NSMutableArray array];
        for (NSString *provider in @[@"cerberus", @"qobuz", @"torbox"]) {
            [snapshot addObject:@{@"link": YTMEightSpineSnapshotLink(provider), @"name": YTMEightSpineName(provider), @"provider": provider}];
        }
        completion(snapshot);
        return;
    }
    YTMStartModuleDownload(index, YTMManifestByteLimit, ^(NSURL *file, NSURL *resolvedURL, NSString *error) {
        NSArray *entries = YTMParseEightSpineDirectory(file ? [NSData dataWithContentsOfURL:file] : nil, resolvedURL ?: index);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (entries.count) completion(entries);
            else YTMFetchEightSpineDirectory([indexes subarrayWithRange:NSMakeRange(1, indexes.count - 1)], completion);
        });
    });
}

static NSDictionary *YTMParseModule(NSData *data) {
    NSString *source = YTMEightSpineSource(data);
    NSString *provider = YTMEightSpineProvider(source);
    if (provider) {
        NSString *name = YTMEightSpineName(provider);
        if ([provider isEqualToString:@"8spine-script"]) {
            NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*name\\s*:\\s*['\"]([^'\"\\r\\n]{1,80})['\"]" options:0 error:nil];
            NSTextCheckingResult *result = [regex firstMatchInString:source options:0 range:NSMakeRange(0, source.length)];
            if (result.numberOfRanges > 1) name = [source substringWithRange:[result rangeAtIndex:1]];
        }
        return @{ @"name": name, @"provider": provider, @"tracks": @[] };
    }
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
    return YTMStartModuleDownload(url, YTMManifestByteLimit, ^(NSURL *file, NSURL *resolvedURL, NSString *error) {
        NSDictionary *catalog = file ? YTMParseModule([NSData dataWithContentsOfURL:file]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *invalid = [url.pathExtension.lowercaseString isEqualToString:@"8spine"]
                ? @"This file is not a recognized 8Spine template-export module."
                : @"The module link must return a valid version 1 music catalog.";
            result(catalog, catalog ? nil : (error ?: invalid));
        });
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
            NSString *error = readError.localizedDescription ?: @"Choose a valid JSON or 8Spine module file up to 512 KiB.";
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
        completion(nil, @"Enter an HTTPS link to a music module or the 8Spine directory.");
        return;
    }
    if (YTMIsEightSpineDirectory(url)) {
        NSArray<NSURL *> *indexes = [url.path hasSuffix:@"/module-source.json"] ? @[url] : @[
            [NSURL URLWithString:@"/module-source.json" relativeToURL:url].absoluteURL,
            [NSURL URLWithString:@"/dist/module-source.json" relativeToURL:url].absoluteURL
        ];
        YTMFetchEightSpineDirectory(indexes, ^(NSArray<NSDictionary *> *entries) {
            NSMutableArray *records = [YTMOnlineModuleRecords() mutableCopy];
            for (NSDictionary *entry in entries) {
                NSString *snapshot = YTMEightSpineSnapshotLink(entry[@"provider"]);
                [records filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *record, NSDictionary *bindings) {
                    return ![record[@"link"] isEqualToString:entry[@"link"]] && ![record[@"link"] isEqualToString:snapshot];
                }]];
                [records addObject:entry];
            }
            if (records.count > 30) {
                completion(nil, @"Remove modules before adding the 8Spine directory.");
                return;
            }
            [NSUserDefaults.standardUserDefaults setObject:records forKey:YTMOnlineModulesKey];
            completion([NSString stringWithFormat:@"%lu 8Spine modules", (unsigned long)entries.count], nil);
        });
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

static NSString *YTMResolvedAudioFormat(NSURL *file, NSString *hint) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:file error:nil];
    NSData *data = [handle readDataUpToLength:12 error:nil];
    [handle closeFile];
    const unsigned char *bytes = data.bytes;
    if (data.length >= 4) {
        if (!memcmp(bytes, "ID3", 3)) return @"mp3";
        if (!memcmp(bytes, "fLaC", 4)) return @"flac";
        if (!memcmp(bytes, "OggS", 4)) return nil;
        if (data.length >= 12 && !memcmp(bytes, "RIFF", 4) && !memcmp(bytes + 8, "WAVE", 4)) return @"wav";
        if (data.length >= 8 && !memcmp(bytes + 4, "ftyp", 4)) return @"m4a";
        if (bytes[0] == 255 && (bytes[1] & 224) == 224) return (bytes[1] & 246) == 240 ? @"aac" : @"mp3";
    }
    NSString *format = [[[hint componentsSeparatedByString:@";"] firstObject] lowercaseString];
    NSDictionary *mimeFormats = @{@"audio/mpeg": @"mp3", @"audio/mp4": @"m4a", @"audio/x-m4a": @"m4a",
        @"audio/aac": @"aac", @"audio/flac": @"flac", @"audio/x-flac": @"flac", @"audio/wav": @"wav", @"audio/x-wav": @"wav"};
    if (format.length && mimeFormats[format]) format = mimeFormats[format];
    if ([@[@"mp3", @"m4a", @"flac", @"wav", @"aac"] containsObject:format]) return format;
    return nil;
}

static NSString *YTMModuleTrackBaseName(NSDictionary *track) {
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
    return name;
}

static NSString *YTMDownloadedModuleTrack(NSDictionary *track, NSURL *directory) {
    NSString *baseName = YTMModuleTrackBaseName(track);
    NSString *title = track[@"title"];
    NSString *artist = track[@"artist"] ?: @"";
    NSDictionary *metadata = [YTMDownloadMetadata allMetadata];
    NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
       includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSString *match = nil;
    for (NSURL *file in files) {
        if (![@[@"mp3", @"m4a", @"wav", @"flac", @"aac"] containsObject:file.pathExtension.lowercaseString]) continue;
        NSDictionary *entry = metadata[file.lastPathComponent];
        BOOL metadataMatch = [entry isKindOfClass:NSDictionary.class] &&
            [entry[@"title"] isKindOfClass:NSString.class] &&
            [entry[@"title"] caseInsensitiveCompare:title] == NSOrderedSame &&
            [[entry[@"author"] isKindOfClass:NSString.class] ? entry[@"author"] : @"" caseInsensitiveCompare:artist] == NSOrderedSame;
        BOOL fileMatch = ![baseName isEqualToString:@"Online track"] &&
            [file.lastPathComponent.stringByDeletingPathExtension caseInsensitiveCompare:baseName] == NSOrderedSame;
        if (!metadataMatch && !fileMatch) continue;
        NSNumber *regularFile = nil;
        [file getResourceValue:&regularFile forKey:NSURLIsRegularFileKey error:nil];
        if (!regularFile.boolValue) continue;
        if (match) return nil;
        match = file.lastPathComponent;
    }
    return match;
}

static NSURL *YTMStageModuleTrack(NSURL *location, NSDictionary *track, NSString **error) {
    NSString *name = YTMModuleTrackBaseName(track);

    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *directory = [YTMOnlineTrackStagingDirectory() URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *fileError = nil;
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&fileError]) {
        *error = fileError.localizedDescription;
        return nil;
    }

    NSString *format = YTMResolvedAudioFormat(location, track[@"format"]);
    if (!format) {
        [manager removeItemAtURL:directory error:nil];
        *error = @"The module did not provide a supported direct audio file.";
        return nil;
    }
    NSURL *destination = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:format]];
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
@property (nonatomic, strong) YTMSpineRuntime *runtime;
@property (nonatomic, copy) NSString *moduleSource;
@property (nonatomic, copy) NSDictionary *moduleInfo;
@property (nonatomic, strong) NSMutableDictionary *moduleSettings;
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
    self.moduleSettings = [NSMutableDictionary dictionary];
    if (self.provider.length) [self loadSpineSource];
    else [self loadCatalog];
}

- (void)dealloc {
    [self.request cancel];
    [self.runtime cancel];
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

- (void)runSpineAction:(NSString *)action argument:(id)argument completion:(void (^)(id, NSString *))result {
    if (self.request || self.runtime || !self.moduleSource.length) return;
    YTMSpineRuntime *runtime = [[YTMSpineRuntime alloc] init];
    self.runtime = runtime;
    __weak typeof(self) weakSelf = self;
    [runtime runInView:self.view source:self.moduleSource action:action argument:argument
              settings:[self.moduleSettings copy] completion:^(id value, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.runtime) return;
        self.runtime = nil;
        result(value, error);
    }];
}

- (void)inspectSpineSource:(NSString *)source error:(NSString *)error {
    if (!source.length) {
        [self setStatus:error ?: @"Couldn't read this 8Spine module."];
        return;
    }
    self.moduleSource = source;
    [self setStatus:@"Opening module…"];
    __weak typeof(self) weakSelf = self;
    [self runSpineAction:@"inspect" argument:nil completion:^(NSDictionary *info, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.moduleInfo = info;
        if ([info[@"name"] length]) self.title = info[@"name"];
        [self setStatus:error ?: @"Search for a track or artist."];
    }];
}

- (void)loadSpineSource {
    if (self.link.isFileURL) {
        [self inspectSpineSource:YTMEightSpineSource([NSData dataWithContentsOfURL:self.link]) error:nil];
        return;
    }
    [self setStatus:@"Loading module…"];
    __weak typeof(self) weakSelf = self;
    self.request = YTMStartModuleDownload(self.link, YTMManifestByteLimit, ^(NSURL *file, NSURL *resolvedURL, NSString *error) {
        NSString *source = file ? YTMEightSpineSource([NSData dataWithContentsOfURL:file]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.request) return;
            self.request = nil;
            [self inspectSpineSource:source error:error];
        });
    });
}

- (void)loadSpineResults:(NSString *)action argument:(NSString *)argument {
    if (!self.moduleInfo || self.request || self.runtime) return;
    self.visibleTracks = @[];
    [self.tableView reloadData];
    [self setStatus:@"Loading module results…"];
    __weak typeof(self) weakSelf = self;
    [self runSpineAction:action argument:argument completion:^(NSArray *tracks, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.visibleTracks = [tracks isKindOfClass:NSArray.class] ? tracks : @[];
        [self setStatus:self.visibleTracks.count ? nil : (error ?: @"No results found.")];
        [self.tableView reloadData];
    }];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    if (!self.provider.length) return;
    NSString *query = YTMModuleText(searchBar.text, 200);
    if (!query.length) return;
    [searchBar resignFirstResponder];
    [self loadSpineResults:@"search" argument:query];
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
    BOOL album = [track[@"kind"] isEqual:@"album"];
    cell.imageView.image = [UIImage systemImageNamed:album ? @"folder" : @"arrow.down.circle"];
    cell.accessibilityHint = album ? @"Opens the files in this release" : @"Imports this track into Downloads";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.request || self.runtime || indexPath.row >= self.visibleTracks.count) return;

    NSDictionary *track = self.visibleTracks[indexPath.row];
    if (![track[@"kind"] isEqual:@"album"]) {
        YTMOfflinePlayerManager *player = YTMOfflinePlayerManager.sharedManager;
        NSString *download = YTMDownloadedModuleTrack(track, player.downloadsDirectoryURL);
        if (download) {
            [player playPlaylist:@[download] startIndex:0];
            [self dismissViewControllerAnimated:YES completion:nil];
            return;
        }
    }
    if (!self.provider.length) {
        [self downloadTrack:track];
        return;
    }
    if ([track[@"kind"] isEqual:@"album"]) {
        [self loadSpineResults:@"files" argument:track[@"id"]];
        return;
    }

    self.navigationItem.prompt = @"Resolving track…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [self runSpineAction:@"resolve" argument:track completion:^(NSDictionary *result, NSString *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSURL *url = [result isKindOfClass:NSDictionary.class] ? YTMModuleHTTPSURL(result[@"url"]) : nil;
        if (!url) {
            [self showDownloadError:error ?: @"The module did not supply a direct HTTPS audio file."];
            return;
        }
        NSString *format = url.pathExtension.lowercaseString;
        if (![@[@"mp3", @"m4a", @"wav", @"flac", @"aac"] containsObject:format]) {
            format = [result[@"format"] isKindOfClass:NSString.class] ? result[@"format"] : @"";
        }
        [self downloadTrack:@{@"url": url, @"title": track[@"title"], @"artist": track[@"artist"], @"format": format}];
    }];
}

- (void)downloadTrack:(NSDictionary *)track {
    self.navigationItem.prompt = @"Downloading track…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    self.request = YTMStartModuleDownload(track[@"url"], YTMAudioByteLimit, ^(NSURL *file, NSURL *resolvedURL, NSString *error) {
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
    [self.runtime cancel];
    self.runtime = nil;
    [self finishSelection:@[]];
}

- (void)showModuleOptions:(UIBarButtonItem *)sender {
    if (self.request || self.runtime) return;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:self.title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    if ([self.moduleInfo[@"settings"] count]) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Module settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self showSpineSettings];
        }]];
    }
    if ([self.moduleInfo[@"cloud"] boolValue]) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Cloud library" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self loadSpineResults:@"cloud" argument:nil];
        }]];
    }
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

- (void)showSpineSettings {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Module settings"
                                                                  message:@"Values apply while this module is open. Its code receives any provider credentials you enter."
                                                           preferredStyle:UIAlertControllerStyleAlert];
    for (NSDictionary *setting in self.moduleInfo[@"settings"]) {
        NSString *key = setting[@"key"];
        NSString *type = setting[@"type"];
        if (![@[@"selector", @"debrid", @"password", @"text"] containsObject:type]) continue;
        [menu addAction:[UIAlertAction actionWithTitle:setting[@"label"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self editSpineSetting:setting key:key];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)editSpineSetting:(NSDictionary *)setting key:(NSString *)key {
    UIAlertController *editor = [UIAlertController alertControllerWithTitle:setting[@"label"] message:setting[@"description"]
                                                               preferredStyle:UIAlertControllerStyleAlert];
    if ([setting[@"type"] isEqual:@"selector"]) {
        for (NSDictionary *option in setting[@"options"]) {
            [editor addAction:[UIAlertAction actionWithTitle:option[@"label"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                self.moduleSettings[key] = option[@"value"];
            }]];
        }
    } else {
        NSString *name = [NSString stringWithFormat:@"%@ %@", key, setting[@"label"]].lowercaseString;
        BOOL secure = [@[@"password", @"debrid"] containsObject:setting[@"type"]] ||
                      [name containsString:@"key"] || [name containsString:@"token"];
        [editor addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.text = self.moduleSettings[key] ?: setting[@"defaultValue"];
            field.secureTextEntry = secure;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        __weak UIAlertController *weakEditor = editor;
        [editor addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSString *value = weakEditor.textFields.firstObject.text ?: @"";
            self.moduleSettings[key] = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }]];
    }
    [editor addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)exportModuleFile {
    if (self.link.isFileURL) {
        [self shareModuleData:[NSData dataWithContentsOfURL:self.link]];
        return;
    }

    self.navigationItem.prompt = @"Preparing module file…";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    self.request = YTMStartModuleDownload(self.link, YTMManifestByteLimit, ^(NSURL *file, NSURL *resolvedURL, NSString *error) {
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
