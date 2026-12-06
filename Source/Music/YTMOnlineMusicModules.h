#import "YTMMusicSource.h"

NSArray<id<YTMMusicSource>> *YTMInstalledOnlineMusicSources(void);

// Installs an HTTPS JSON catalog. Completion runs on the main queue.
void YTMInstallOnlineMusicModule(NSString *link, void (^completion)(NSString *name, NSString *error));

// Installs a local module copy and reports the validated name on the main queue.
UIViewController *YTMModuleFilePicker(void (^completion)(NSString *name, NSString *error));

void YTMRemoveStagedOnlineTracks(NSArray<NSURL *> *files);
