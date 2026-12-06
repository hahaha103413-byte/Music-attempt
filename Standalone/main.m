#import <UIKit/UIKit.h>
#import "../Source/Prefs/YTMDownloads.h"
#import "../Source/Prefs/YTMSettingsAppearance.h"

@interface MusicAttemptLibraryController : YTMDownloads
@end

@implementation MusicAttemptLibraryController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Music-attempt";
    self.navigationController.navigationBar.tintColor = YTMSettingsAccentColor();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Layout"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(chooseLayout:)];
    __weak typeof(self) weakSelf = self;
    UIMenu *listening = [UIMenu menuWithTitle:@"" children:@[
        [UIAction actionWithTitle:@"For You" image:[UIImage systemImageNamed:@"music.note.list"] identifier:nil
                           handler:^(UIAction *action) { [weakSelf showRecommendations]; }],
        [UIAction actionWithTitle:@"Equalizer" image:[UIImage systemImageNamed:@"slider.horizontal.3"] identifier:nil
                           handler:^(UIAction *action) { [weakSelf showEqualizer]; }]
    ]];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Listening" menu:listening];
}

- (void)chooseLayout:(UIBarButtonItem *)sender {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Library layout"
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *titles = @[@"System", @"Studio", @"Hi-Fi"];
    for (NSUInteger index = 0; index < titles.count; index++) {
        YTMSettingsLayout layout = (YTMSettingsLayout)index;
        [menu addAction:[UIAlertAction actionWithTitle:titles[index] style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) {
            if (layout == YTMCurrentSettingsLayout()) return;
            YTMSetSettingsLayout(layout);
            MusicAttemptLibraryController *library = [[MusicAttemptLibraryController alloc] init];
            [self.navigationController setViewControllers:@[library] animated:NO];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem = sender;
    [self presentViewController:menu animated:YES completion:nil];
}

@end

@interface MusicAttemptAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation MusicAttemptAppDelegate

@end

@interface MusicAttemptSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation MusicAttemptSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    MusicAttemptLibraryController *library = [[MusicAttemptLibraryController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:library];
    navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = navigation;
    [self.window makeKeyAndVisible];
}

@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(MusicAttemptAppDelegate.class));
    }
}
