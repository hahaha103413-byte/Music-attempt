#import "YTMSettingsAppearance.h"

static NSString * const YTMSettingsLayoutKey = @"YTMusicUltimateSettingsLayout";

YTMSettingsLayout YTMCurrentSettingsLayout(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
#if defined(MUSIC_ATTEMPT_STANDALONE)
    if (![defaults objectForKey:YTMSettingsLayoutKey]) return YTMSettingsLayoutStudio;
#endif
    NSInteger value = [defaults integerForKey:YTMSettingsLayoutKey];
    switch (value) {
        case YTMSettingsLayoutStudio:
        case YTMSettingsLayoutHiFi:
            return (YTMSettingsLayout)value;
        default:
            return YTMSettingsLayoutSystem;
    }
}

void YTMSetSettingsLayout(YTMSettingsLayout layout) {
    [NSUserDefaults.standardUserDefaults setInteger:layout forKey:YTMSettingsLayoutKey];
}

UIColor *YTMLayoutBackgroundColor(YTMSettingsLayout layout) {
    if (layout == YTMSettingsLayoutStudio) return [UIColor colorWithRed:0.06 green:0.09 blue:0.08 alpha:1.0];
    if (layout == YTMSettingsLayoutHiFi) return [UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:1.0];
    return UIColor.systemGroupedBackgroundColor;
}

UIColor *YTMLayoutSurfaceColor(YTMSettingsLayout layout) {
    if (layout == YTMSettingsLayoutStudio) return [UIColor colorWithRed:0.10 green:0.15 blue:0.13 alpha:1.0];
    if (layout == YTMSettingsLayoutHiFi) return [UIColor colorWithRed:0.08 green:0.10 blue:0.14 alpha:1.0];
    return UIColor.secondarySystemGroupedBackgroundColor;
}

UIFont *YTMLayoutFont(YTMSettingsLayout layout, CGFloat size, UIFontWeight weight, UIFontTextStyle textStyle) {
    UIFont *font = [UIFont systemFontOfSize:size weight:weight];
    if (layout == YTMSettingsLayoutStudio) {
        UIFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
        if (rounded) font = [UIFont fontWithDescriptor:rounded size:size];
    }
    return [[UIFontMetrics metricsForTextStyle:textStyle] scaledFontForFont:font];
}

UIColor *YTMSettingsAccentColor(void) {
    switch (YTMCurrentSettingsLayout()) {
        case YTMSettingsLayoutStudio:
            return [UIColor colorWithRed:0.51 green:0.89 blue:0.67 alpha:1.0];
        case YTMSettingsLayoutHiFi:
            return [UIColor colorWithRed:0.74 green:0.87 blue:0.99 alpha:1.0];
        case YTMSettingsLayoutSystem:
            break;
    }
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:1.0 green:0.44 blue:0.50 alpha:1.0]
            : [UIColor colorWithRed:0.78 green:0.15 blue:0.25 alpha:1.0];
    }];
}

UITableView *YTMCreateSettingsTable(UIViewController<UITableViewDataSource, UITableViewDelegate> *controller) {
    YTMSettingsLayout layout = YTMCurrentSettingsLayout();
    UIColor *background = YTMLayoutBackgroundColor(layout);
    UITableViewStyle tableStyle = layout == YTMSettingsLayoutHiFi ? UITableViewStyleGrouped : UITableViewStyleInsetGrouped;

    UINavigationController *navigation = controller.navigationController;
    navigation.overrideUserInterfaceStyle = layout == YTMSettingsLayoutSystem
        ? UIUserInterfaceStyleUnspecified : UIUserInterfaceStyleDark;
    navigation.navigationBar.tintColor = YTMSettingsAccentColor();
    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = background;
    appearance.shadowColor = UIColor.clearColor;
    navigation.navigationBar.standardAppearance = appearance;
    navigation.navigationBar.scrollEdgeAppearance = appearance;
    navigation.navigationBar.compactAppearance = appearance;

    controller.view.backgroundColor = background;
    controller.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:tableStyle];
    table.translatesAutoresizingMaskIntoConstraints = NO;
    table.backgroundColor = background;
    if (layout == YTMSettingsLayoutStudio) {
        table.separatorStyle = UITableViewCellSeparatorStyleNone;
    }
    table.rowHeight = UITableViewAutomaticDimension;
    table.estimatedRowHeight = 60;
    table.dataSource = controller;
    table.delegate = controller;
    [controller.view addSubview:table];

    [NSLayoutConstraint activateConstraints:@[
        [table.topAnchor constraintEqualToAnchor:controller.view.topAnchor],
        [table.bottomAnchor constraintEqualToAnchor:controller.view.bottomAnchor],
        [table.leadingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.leadingAnchor],
        [table.trailingAnchor constraintEqualToAnchor:controller.view.safeAreaLayoutGuide.trailingAnchor],
    ]];
    return table;
}

UIImage *YTMSettingsBadge(NSString *symbol, UIColor *color) {
    YTMSettingsLayout layout = YTMCurrentSettingsLayout();
    CGFloat cornerRadius = 10;
    if (layout == YTMSettingsLayoutStudio) {
        color = YTMSettingsAccentColor();
        cornerRadius = 17;
    } else if (layout == YTMSettingsLayoutHiFi) {
        color = YTMSettingsAccentColor();
        cornerRadius = 4;
    }
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    UIImage *image = [UIImage systemImageNamed:symbol withConfiguration:configuration];
    if (!image) return nil;

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(34, 34)];
    UIImage *badge = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[color colorWithAlphaComponent:0.16] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 34, 34) cornerRadius:cornerRadius] fill];
        UIImage *glyph = [image imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
        [glyph drawAtPoint:CGPointMake((34 - glyph.size.width) / 2, (34 - glyph.size.height) / 2)];
    }];
    return [badge imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

UISwitch *YTMSettingsSwitch(NSString *title, BOOL on) {
    UISwitch *control = [[UISwitch alloc] init];
    control.onTintColor = YTMSettingsAccentColor();
    control.accessibilityLabel = title;
    control.on = on;
    return control;
}

@implementation YTMSettingsCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        YTMSettingsLayout layout = YTMCurrentSettingsLayout();
        UIFontWeight weight = layout == YTMSettingsLayoutStudio ? UIFontWeightSemibold : UIFontWeightMedium;
        if (layout != YTMSettingsLayoutSystem) self.backgroundColor = YTMLayoutSurfaceColor(layout);
        self.textLabel.font = YTMLayoutFont(layout, 17, weight, UIFontTextStyleBody);
        self.textLabel.adjustsFontForContentSizeCategory = YES;
        self.textLabel.numberOfLines = 0;
        self.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        self.detailTextLabel.adjustsFontForContentSizeCategory = YES;
        self.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        self.detailTextLabel.numberOfLines = 0;

        CGFloat rowHeight = layout == YTMSettingsLayoutStudio ? 64 : 56;
        NSLayoutConstraint *minimumHeight = [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:rowHeight];
        minimumHeight.priority = UILayoutPriorityRequired - 1;
        minimumHeight.active = YES;
    }
    return self;
}

@end
