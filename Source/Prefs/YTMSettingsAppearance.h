#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, YTMSettingsLayout) {
    YTMSettingsLayoutSystem,
    YTMSettingsLayoutStudio,
    YTMSettingsLayoutHiFi,
};

YTMSettingsLayout YTMCurrentSettingsLayout(void);
void YTMSetSettingsLayout(YTMSettingsLayout layout);
UIColor *YTMLayoutBackgroundColor(YTMSettingsLayout layout);
UIColor *YTMLayoutSurfaceColor(YTMSettingsLayout layout);
UIFont *YTMLayoutFont(YTMSettingsLayout layout, CGFloat size, UIFontWeight weight, UIFontTextStyle textStyle);

UITableView *YTMCreateSettingsTable(UIViewController<UITableViewDataSource, UITableViewDelegate> *controller);
UIColor *YTMSettingsAccentColor(void);
UIImage *YTMSettingsBadge(NSString *symbol, UIColor *color);
UISwitch *YTMSettingsSwitch(NSString *title, BOOL on);

@interface YTMSettingsCell : UITableViewCell
@end
