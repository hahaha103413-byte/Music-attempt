#import "YTMMusicSource.h"
#import "../Player/YTMOfflinePlayerManager.h"
#import <AVFoundation/AVFoundation.h>
#if defined(MUSIC_ATTEMPT_STANDALONE)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#endif

@interface YTMFilesMusicPicker : UIDocumentPickerViewController <UIDocumentPickerDelegate>
@property (nonatomic, copy) YTMMusicSourceSelection selection;
@end

@implementation YTMFilesMusicPicker

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    YTMMusicSourceSelection selection = self.selection;
    self.selection = nil;
    if (!selection) return;

    // Import mode provides local copies. Wait for the picker animation before updating the library UI.
    if (self.presentingViewController) {
        [self dismissViewControllerAnimated:YES completion:^{ selection(urls); }];
    } else {
        selection(urls);
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    YTMMusicSourceSelection selection = self.selection;
    self.selection = nil;
    if (selection) selection(@[]);
}

@end

@interface YTMFilesMusicSource : NSObject <YTMMusicSource>
@end

@implementation YTMFilesMusicSource

- (NSString *)title {
    return @"Files";
}

- (UIViewController *)makePickerWithSelection:(YTMMusicSourceSelection)selection {
#if defined(MUSIC_ATTEMPT_STANDALONE)
    YTMFilesMusicPicker *picker = [[YTMFilesMusicPicker alloc] initForOpeningContentTypes:@[UTTypeMP3, UTTypeMPEG4Audio] asCopy:YES];
#else
    YTMFilesMusicPicker *picker = [[YTMFilesMusicPicker alloc] initWithDocumentTypes:@[@"public.mp3", @"public.mpeg-4-audio", @"com.apple.m4a-audio"]
                                                                            inMode:UIDocumentPickerModeImport];
#endif
    picker.allowsMultipleSelection = YES;
    picker.delegate = picker;
    picker.selection = selection;
    return picker;
}

@end

NSArray<id<YTMMusicSource>> *YTMBuiltInMusicSources(void) {
    return @[[[YTMFilesMusicSource alloc] init]];
}

static BOOL YTMLibraryNameExists(NSFileManager *manager, NSURL *directory, NSString *baseName) {
    // Artwork is keyed by base name, so both audio extensions share the same namespace.
    for (NSString *extension in @[@"mp3", @"m4a", @"flac", @"wav", @"aac", @"png"]) {
        NSURL *candidate = [directory URLByAppendingPathComponent:[baseName stringByAppendingPathExtension:extension]];
        if ([manager fileExistsAtPath:candidate.path]) return YES;
    }
    return NO;
}

static NSString *YTMImportMusicFile(NSURL *source, NSURL *directory, NSFileManager *manager) {
    NSString *extension = source.pathExtension.lowercaseString;
    if (!source.isFileURL || ![@[@"mp3", @"m4a", @"flac", @"wav", @"aac"] containsObject:extension]) return @"The file is not a supported audio format.";

    BOOL scoped = [source startAccessingSecurityScopedResource];
    NSNumber *regularFile = nil;
    [source getResourceValue:&regularFile forKey:NSURLIsRegularFileKey error:nil];
    NSURL *temporary = [directory URLByAppendingPathComponent:[[NSString stringWithFormat:@".import-%@", NSUUID.UUID.UUIDString]
                                                               stringByAppendingPathExtension:extension]];
    NSError *copyError = nil;
    BOOL copied = regularFile.boolValue && [manager copyItemAtURL:source toURL:temporary error:&copyError];
    if (scoped) [source stopAccessingSecurityScopedResource];
    if (!copied) {
        [manager removeItemAtURL:temporary error:nil];
        return copyError.localizedDescription ?: @"The source is not a readable file.";
    }

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:temporary options:nil];
    if (!asset.isPlayable || asset.hasProtectedContent || ![asset tracksWithMediaType:AVMediaTypeAudio].count) {
        [manager removeItemAtURL:temporary error:nil];
        return @"The file does not contain playable, unprotected audio.";
    }

    NSString *name = source.lastPathComponent.stringByDeletingPathExtension;
    if (!name.length || [name hasPrefix:@"."]) name = @"Imported track";
    NSString *candidate = name;
    for (NSUInteger suffix = 2; YTMLibraryNameExists(manager, directory, candidate); suffix++) {
        candidate = [NSString stringWithFormat:@"%@ (%lu)", name, (unsigned long)suffix];
    }
    NSURL *destination = [directory URLByAppendingPathComponent:[candidate stringByAppendingPathExtension:extension]];
    NSError *moveError = nil;
    if (![manager moveItemAtURL:temporary toURL:destination error:&moveError]) {
        [manager removeItemAtURL:temporary error:nil];
        return moveError.localizedDescription ?: @"The file could not be saved.";
    }
    return nil;
}

void YTMImportMusicFiles(NSArray<NSURL *> *files, void (^completion)(NSUInteger imported, NSArray<NSString *> *failures)) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("org.ytmusicultimate.music-import", DISPATCH_QUEUE_SERIAL);
    });
    NSArray<NSURL *> *selection = [files copy];
    NSURL *directory = [YTMOfflinePlayerManager.sharedManager downloadsDirectoryURL];
    dispatch_async(queue, ^{
        NSFileManager *manager = [[NSFileManager alloc] init];
        NSError *directoryError = nil;
        [manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&directoryError];
        NSMutableArray<NSString *> *failures = [NSMutableArray array];
        NSUInteger imported = 0;
        for (NSURL *file in selection) {
            @autoreleasepool {
                NSString *failure = directoryError ? directoryError.localizedDescription : YTMImportMusicFile(file, directory, manager);
                if (failure) {
                    [failures addObject:[NSString stringWithFormat:@"%@: %@", file.lastPathComponent ?: @"Audio file", failure]];
                } else {
                    imported++;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(imported, [failures copy]); });
    });
}
