#import <UIKit/UIKit.h>

// Sources hand off locally readable audio files to the library. An empty selection means cancellation.
typedef void (^YTMMusicSourceSelection)(NSArray<NSURL *> *files);

@protocol YTMMusicSource <NSObject>
@property (nonatomic, copy, readonly) NSString *title;
- (UIViewController *)makePickerWithSelection:(YTMMusicSourceSelection)selection;
@end

NSArray<id<YTMMusicSource>> *YTMBuiltInMusicSources(void);

// Completion runs on the main queue. Each failure describes one file that could not be added.
void YTMImportMusicFiles(NSArray<NSURL *> *files, void (^completion)(NSUInteger imported, NSArray<NSString *> *failures));
