#import <Foundation/Foundation.h>

static inline NSURL *YTMLibraryDirectory(void) {
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                           inDomains:NSUserDomainMask].lastObject;
#if defined(MUSIC_ATTEMPT_STANDALONE)
    return [documents URLByAppendingPathComponent:@"Music Library" isDirectory:YES];
#else
    return [documents URLByAppendingPathComponent:@"YTMusicUltimate" isDirectory:YES];
#endif
}
