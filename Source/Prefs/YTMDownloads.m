#import "../Music/YTMOnlineMusicModules.h"
#import "YTMDownloads.h"
#import "YTMSettingsAppearance.h"
#import "../Player/YTMOfflinePlayerManager.h"
#import "../Player/YTMOfflinePlayerViewController.h"
#import "../Utils/YTMDownloadMetadata.h"

#if !defined(MUSIC_ATTEMPT_STANDALONE)
#import "../Headers/YTAlertView.h"

@interface UIViewController (YTMNativePlayer)
+ (void)ytm_playVideoWithID:(NSString *)videoId fromSender:(id)sender;
@end
#endif

@interface YTMDownloads ()
@property (nonatomic) YTMSettingsLayout musicLayout;
@property (nonatomic, strong) UILabel *libraryTitle;
@property (nonatomic, strong) UIButton *musicSourcesButton;
@property (nonatomic, strong) UIStackView *libraryFeature;
@property (nonatomic) BOOL sortPlaylistByTitle;
@property (nonatomic, copy) NSArray<NSString *> *homePlaylists;
@property (nonatomic, copy) NSArray<NSString *> *homeRecentFiles;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *trackThumbnails;
@end

@implementation YTMDownloads

- (void)viewDidLoad {
    [super viewDidLoad];

    self.musicLayout = YTMCurrentSettingsLayout();
    BOOL customLayout = self.musicLayout != YTMSettingsLayoutSystem;
    self.selectedAudioFiles = [NSMutableSet set];
    self.trackThumbnails = [[NSCache alloc] init];
    self.trackThumbnails.countLimit = 150;

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:customLayout ? UITableViewStyleGrouped : UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor colorWithRed:3/255.0 green:3/255.0 blue:3/255.0 alpha:1.0];
    if (customLayout) {
        self.tableView.backgroundColor = YTMLayoutBackgroundColor(self.musicLayout);
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        self.tableView.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        self.view.backgroundColor = self.tableView.backgroundColor;
    }
    [self.view addSubview:self.tableView];

    // Segmented control for All Tracks vs Playlists
    self.segmentedControl = [[UISegmentedControl alloc] initWithItems:customLayout ? @[@"Tracks", @"Playlists", @"Home"] : @[@"All Tracks", @"Playlists"]];
    self.segmentedControl.selectedSegmentIndex = customLayout ? 2 : 0;
    // Use a subtle neutral highlight instead of inheriting the app's red tint;
    // leave the native control styling intact for its Liquid Glass appearance.
    self.segmentedControl.selectedSegmentTintColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    [self.segmentedControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor]} forState:UIControlStateSelected];
    [self.segmentedControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [[UIColor whiteColor] colorWithAlphaComponent:0.7]} forState:UIControlStateNormal];
    [self.segmentedControl addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    
    UIView *headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.frame.size.width, 64)];
    self.segmentedControl.frame = CGRectMake(16, 16, self.view.frame.size.width - 72, 36);
    self.segmentedControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [headerView addSubview:self.segmentedControl];
    if (customLayout) {
        self.libraryTitle = [[UILabel alloc] init];
        self.libraryTitle.text = LOC(@"DOWNLOADS");
        self.libraryTitle.font = YTMLayoutFont(self.musicLayout, 32, UIFontWeightBold, UIFontTextStyleLargeTitle);
        self.libraryTitle.adjustsFontForContentSizeCategory = YES;
        self.libraryTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
        self.libraryTitle.numberOfLines = 0;
        self.libraryTitle.textColor = UIColor.whiteColor;
        [headerView addSubview:self.libraryTitle];

        self.segmentedControl.selectedSegmentTintColor = YTMSettingsAccentColor();
        [self.segmentedControl setTitleTextAttributes:@{ NSForegroundColorAttributeName: UIColor.blackColor }
                                           forState:UIControlStateSelected];
    }

    // Put the trash button in the table's visible header, beside the filter.
    self.deleteSelectionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.deleteSelectionButton.frame = CGRectMake(MAX(0, self.view.frame.size.width - 48), 16, 36, 36);
    self.deleteSelectionButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.deleteSelectionButton setImage:[UIImage systemImageNamed:@"trash.fill"] forState:UIControlStateNormal];
    self.deleteSelectionButton.tintColor = [UIColor systemRedColor];
    [self.deleteSelectionButton addTarget:self action:@selector(didTapDeleteSelectionButton) forControlEvents:UIControlEventTouchUpInside];
    [headerView addSubview:self.deleteSelectionButton];
    self.musicSourcesButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *sourceIcon = [UIImage systemImageNamed:@"folder.badge.plus"] ?: [UIImage systemImageNamed:@"plus"];
    [self.musicSourcesButton setImage:sourceIcon forState:UIControlStateNormal];
    self.musicSourcesButton.tintColor = customLayout ? YTMSettingsAccentColor() : UIColor.whiteColor;
    self.musicSourcesButton.accessibilityLabel = @"Music sources";
    [self.musicSourcesButton addTarget:self action:@selector(showMusicSources:) forControlEvents:UIControlEventTouchUpInside];
    [headerView addSubview:self.musicSourcesButton];
    self.tableView.tableHeaderView = headerView;

    self.miniPlayerView = [[YTMOfflineMiniPlayerView alloc] initWithFrame:CGRectZero];
    self.miniPlayerView.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weakSelf = self;
    self.miniPlayerView.onTapExpandBlock = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        YTMOfflinePlayerViewController *playerVC = [[YTMOfflinePlayerViewController alloc] init];
        playerVC.modalPresentationStyle = UIModalPresentationFullScreen;
        [strongSelf presentViewController:playerVC animated:YES completion:nil];
    };
    [self.view addSubview:self.miniPlayerView];

#if defined(MUSIC_ATTEMPT_STANDALONE)
    CGFloat headerInset = 0;
#else
    CGFloat headerInset = 54;
#endif
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:headerInset],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.miniPlayerView.topAnchor],

        [self.miniPlayerView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:customLayout ? 12 : 0],
        [self.miniPlayerView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:customLayout ? -12 : 0],
        [self.miniPlayerView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:customLayout ? -6 : 0],
        [self.miniPlayerView.heightAnchor constraintEqualToConstant:64]
    ]];

    [self maybeShowEmptyState];
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self updateDeleteSelectionButton];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:@"ReloadDataNotification" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onTrackChanged) name:YTMOfflinePlayerTrackDidChangeNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self updateDeleteSelectionButton];
    [self.tableView reloadData];
    if (self.miniPlayerView) {
        [self.miniPlayerView updateState];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self.trackThumbnails removeAllObjects];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.tableView.tableHeaderView) {
        UIView *header = self.tableView.tableHeaderView;
        CGFloat width = self.tableView.bounds.size.width;
        if (width <= 0) return;

        CGFloat controlsTop = 16;
        if (self.libraryTitle) {
            CGFloat titleHeight = [self.libraryTitle sizeThatFits:CGSizeMake(MAX(0, width - 32), CGFLOAT_MAX)].height;
            self.libraryTitle.frame = CGRectMake(16, 10, MAX(0, width - 32), ceil(titleHeight));
            controlsTop = CGRectGetMaxY(self.libraryTitle.frame) + 12;
        }
        CGFloat featureTop = controlsTop + 48;
        CGFloat featureHeight = 0;
        if (self.libraryFeature) {
            CGFloat featureWidth = MAX(0, width - 32);
            featureHeight = [self.libraryFeature systemLayoutSizeFittingSize:CGSizeMake(featureWidth, UILayoutFittingCompressedSize.height)
                                              withHorizontalFittingPriority:UILayoutPriorityRequired
                                                    verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
            self.libraryFeature.frame = CGRectMake(16, featureTop, featureWidth, ceil(featureHeight));
        }
        CGSize size = CGSizeMake(width, featureTop + ceil(featureHeight));
        CGFloat sourceX = MAX(0, width - (self.deleteSelectionButton.hidden ? 48 : 92));
        self.segmentedControl.frame = CGRectMake(16, controlsTop, MAX(0, sourceX - 24), 36);
        self.musicSourcesButton.frame = CGRectMake(sourceX, controlsTop - 4, 44, 44);
        self.deleteSelectionButton.frame = CGRectMake(MAX(0, width - 48), controlsTop, 36, 36);
        if (!CGSizeEqualToSize(header.frame.size, size)) {
            header.frame = (CGRect){ CGPointZero, size };
            self.tableView.tableHeaderView = header;
        }
    }
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    self.selectedPlaylistFilter = nil;
    self.sortPlaylistByTitle = NO;
    [self.selectedAudioFiles removeAllObjects];
    self.isSelectingAudioFiles = NO;
    [self updateDeleteSelectionButton];
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self.tableView reloadData];
}

- (void)updateDeleteSelectionButton {
    BOOL showingTracks = self.segmentedControl.selectedSegmentIndex == 0;
    BOOL editingPlaylist = self.musicLayout != YTMSettingsLayoutSystem && self.selectedPlaylistFilter != nil;
    self.deleteSelectionButton.hidden = !showingTracks || editingPlaylist;
    [self.view setNeedsLayout];
    self.deleteSelectionButton.tintColor = [UIColor systemRedColor];
    UIImage *icon = [UIImage systemImageNamed:self.isSelectingAudioFiles ? @"trash.fill" : @"trash"];
    [self.deleteSelectionButton setImage:icon forState:UIControlStateNormal];
    self.deleteSelectionButton.accessibilityLabel = self.isSelectingAudioFiles ? @"Delete selected downloads" : @"Select downloads to delete";
}

- (void)didTapDeleteSelectionButton {
    if (self.segmentedControl.selectedSegmentIndex != 0) return;

    if (!self.isSelectingAudioFiles) {
        self.isSelectingAudioFiles = YES;
        [self.selectedAudioFiles removeAllObjects];
        [self updateDeleteSelectionButton];
        [self.tableView reloadData];
        return;
    }

    if (self.selectedAudioFiles.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No Songs Selected" message:@"Please select at least one song to delete." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.isSelectingAudioFiles = NO;
            [self.selectedAudioFiles removeAllObjects];
            [self updateDeleteSelectionButton];
            [self.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSSet *filesToDelete = [self.selectedAudioFiles copy];
    NSURL *downloadsURL = [YTMOfflinePlayerManager.sharedManager downloadsDirectoryURL];
    NSFileManager *fileManager = [NSFileManager defaultManager];

    for (NSString *fileName in filesToDelete) {
        NSURL *audioURL = [downloadsURL URLByAppendingPathComponent:fileName];
        NSString *baseName = [fileName stringByDeletingPathExtension];
        NSURL *artworkURL = [downloadsURL URLByAppendingPathComponent:[baseName stringByAppendingPathExtension:@"png"]];
        [fileManager removeItemAtURL:audioURL error:nil];
        [fileManager removeItemAtURL:artworkURL error:nil];
        [YTMDownloadMetadata removeMetadataForFileName:fileName];
    }

    [self.selectedAudioFiles removeAllObjects];
    self.isSelectingAudioFiles = NO;
    [self updateDeleteSelectionButton];
    [self refreshAudioFiles];
    [self.tableView reloadData];
    [self maybeShowEmptyState];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
}

- (void)maybeShowEmptyState {
    if (self.audioFiles.count == 0 && self.segmentedControl.selectedSegmentIndex == 0) {
        if (!self.imageView) {
            UIImage *emptyIcon = nil;
#if !defined(MUSIC_ATTEMPT_STANDALONE)
            emptyIcon = [UIImage imageNamed:@"yt_outline_audio_48pt" inBundle:NSBundle.mainBundle compatibleWithTraitCollection:nil];
#endif
            if (!emptyIcon) emptyIcon = [UIImage systemImageNamed:@"music.note.list"];
            self.imageView = [[UIImageView alloc] initWithImage:emptyIcon];
            self.imageView.contentMode = UIViewContentModeScaleAspectFit;
            self.imageView.tintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
            self.imageView.translatesAutoresizingMaskIntoConstraints = NO;
            [self.tableView addSubview:self.imageView];

            self.label = [[UILabel alloc] initWithFrame:CGRectZero];
            self.label.text = LOC(@"EMPTY");
            self.label.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
            self.label.numberOfLines = 0;
            self.label.font = [UIFont systemFontOfSize:16];
            self.label.textAlignment = NSTextAlignmentCenter;
            self.label.translatesAutoresizingMaskIntoConstraints = NO;
            [self.label sizeToFit];
            [self.tableView addSubview:self.label];

            [NSLayoutConstraint activateConstraints:@[
                [self.imageView.centerXAnchor constraintEqualToAnchor:self.tableView.centerXAnchor],
                [self.imageView.bottomAnchor constraintEqualToAnchor:self.tableView.centerYAnchor constant:-30],
                [self.imageView.widthAnchor constraintEqualToConstant:48],
                [self.imageView.heightAnchor constraintEqualToConstant:48],

                [self.label.centerXAnchor constraintEqualToAnchor:self.tableView.centerXAnchor],
                [self.label.topAnchor constraintEqualToAnchor:self.imageView.bottomAnchor constant:20],
                [self.label.leadingAnchor constraintEqualToAnchor:self.tableView.leadingAnchor constant:20],
                [self.label.trailingAnchor constraintEqualToAnchor:self.tableView.trailingAnchor constant:-20],
            ]];
        }
        self.imageView.hidden = NO;
        self.label.hidden = NO;
    } else {
        self.imageView.hidden = YES;
        self.label.hidden = YES;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadData {
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self.tableView reloadData];
}

- (void)onTrackChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.segmentedControl.selectedSegmentIndex == 2) [self rebuildLibraryFeature];
        [self.tableView reloadData];
    });
}

- (NSArray<NSString *> *)downloadedAudioFiles {
    NSURL *downloadsURL = [YTMOfflinePlayerManager.sharedManager downloadsDirectoryURL];
    [[NSFileManager defaultManager] createDirectoryAtURL:downloadsURL withIntermediateDirectories:YES attributes:nil error:nil];

    NSArray *allFiles = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:downloadsURL.path error:nil];

    return [allFiles filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *file, NSDictionary *bindings) {
        return ![file hasPrefix:@"."] && [@[@"mp3", @"m4a", @"flac", @"wav", @"aac"] containsObject:file.pathExtension.lowercaseString];
    }]];
}

- (void)refreshAudioFiles {
    [self.trackThumbnails removeAllObjects];
    NSArray<NSString *> *filtered = [self downloadedAudioFiles];
    if (!filtered) return;

    if (self.selectedPlaylistFilter) {
        NSArray *playlistTracks = [YTMDownloadMetadata tracksForPlaylist:self.selectedPlaylistFilter];
        NSMutableArray *matched = [NSMutableArray array];
        NSMutableSet *matchedFiles = [NSMutableSet set];
        for (NSString *track in playlistTracks) {
            for (NSString *file in filtered) {
                if ([file localizedCaseInsensitiveCompare:track] == NSOrderedSame || [file.lastPathComponent localizedCaseInsensitiveCompare:track.lastPathComponent] == NSOrderedSame) {
                    if (![matchedFiles containsObject:file]) {
                        [matchedFiles addObject:file];
                        [matched addObject:file];
                    }
                    break;
                }
            }
        }
        if (self.sortPlaylistByTitle) {
            NSMutableDictionary<NSString *, NSString *> *titles = [NSMutableDictionary dictionaryWithCapacity:matched.count];
            for (NSString *file in matched) titles[file] = [self displayTitleForFile:file];
            [matched sortUsingComparator:^NSComparisonResult(NSString *first, NSString *second) {
                return [titles[first] localizedStandardCompare:titles[second]];
            }];
        }
        self.audioFiles = matched;
    } else {
        self.audioFiles = [NSMutableArray arrayWithArray:filtered];
    }

    [self maybeShowEmptyState];
}

#pragma mark - Music Sources

- (void)showMusicSources:(UIButton *)sender {
    UIAlertController *chooser = [UIAlertController alertControllerWithTitle:@"Music sources"
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    NSArray<id<YTMMusicSource>> *sources = [YTMBuiltInMusicSources() arrayByAddingObjectsFromArray:YTMInstalledOnlineMusicSources()];
    for (id<YTMMusicSource> source in sources) {
        [chooser addAction:[UIAlertAction actionWithTitle:source.title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            UIViewController *picker = [source makePickerWithSelection:^(NSArray<NSURL *> *files) {
                if (!files.count) return;
                __strong typeof(weakSelf) self = weakSelf;
                if (self) [self importMusicFiles:files];
                else YTMRemoveStagedOnlineTracks(files);
            }];
            [weakSelf presentViewController:picker animated:YES completion:nil];
        }]];
    }
    [chooser addAction:[UIAlertAction actionWithTitle:@"Add Module Link" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf promptForMusicModuleLink];
    }]];
    [chooser addAction:[UIAlertAction actionWithTitle:@"Import Module File" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIViewController *picker = YTMModuleFilePicker(^(NSString *name, NSString *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self.view.window || self.presentedViewController) return;
            NSString *message = error ?: [NSString stringWithFormat:@"%@ is available in Music sources.", name];
            UIAlertController *result = [UIAlertController alertControllerWithTitle:error ? @"Couldn't import module" : @"Module installed"
                                                                            message:message preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:result animated:YES completion:nil];
        });
        [weakSelf presentViewController:picker animated:YES completion:nil];
    }]];
    [chooser addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    chooser.popoverPresentationController.sourceView = sender;
    chooser.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:chooser animated:YES completion:nil];
}

- (void)promptForMusicModuleLink {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Add Module Link"
                                                                    message:@"Paste an HTTPS module link or the 8Spine directory link."
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://8spine-modules.pages.dev/";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];

    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakPrompt = prompt;
    [prompt addAction:[UIAlertAction actionWithTitle:@"Install" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *link = weakPrompt.textFields.firstObject.text;
        weakSelf.musicSourcesButton.enabled = NO;
        YTMInstallOnlineMusicModule(link, ^(NSString *name, NSString *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.musicSourcesButton.enabled = YES;
            NSString *message = error ?: [NSString stringWithFormat:@"%@ is available in Music sources.", name];
            UIAlertController *result = [UIAlertController alertControllerWithTitle:error ? @"Couldn't install module" : @"Module installed"
                                                                            message:message
                                                                     preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            // Validation failures can arrive before the install prompt finishes dismissing.
            id<UIViewControllerTransitionCoordinator> transition = self.transitionCoordinator;
            void (^presentResult)(void) = ^{
                if (self.view.window && !self.presentedViewController) [self presentViewController:result animated:YES completion:nil];
            };
            if (transition) {
                [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) { presentResult(); }];
            } else {
                presentResult();
            }
        });
    }]];
    [prompt addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)importMusicFiles:(NSArray<NSURL *> *)files {
    self.musicSourcesButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    YTMImportMusicFiles(files, ^(NSUInteger imported, NSArray<NSString *> *failures) {
        YTMRemoveStagedOnlineTracks(files);
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        self.musicSourcesButton.enabled = YES;
        if (imported) {
            [self showLibraryTracks];
            [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
        }

        NSString *message = [NSString stringWithFormat:@"%lu added, %lu skipped.", (unsigned long)imported, (unsigned long)failures.count];
        if (failures.count) {
            NSArray *details = [failures subarrayWithRange:NSMakeRange(0, MIN(failures.count, 3))];
            message = [message stringByAppendingFormat:@"\n\n%@", [details componentsJoinedByString:@"\n"]];
        }
        UIAlertController *result = [UIAlertController alertControllerWithTitle:imported ? @"Import complete" : @"Couldn't import tracks"
                                                                        message:message
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        if (self.view.window && !self.presentedViewController) [self presentViewController:result animated:YES completion:nil];
    });
}

#pragma mark - Library Dashboard

- (NSString *)displayTitleForFile:(NSString *)file {
    NSString *title = [YTMDownloadMetadata metadataForFileName:file][@"title"];
    if (title.length) return title;
    NSString *name = file.stringByDeletingPathExtension;
    NSRange separator = [name rangeOfString:@" - "];
    return separator.location == NSNotFound ? name : [name substringFromIndex:NSMaxRange(separator)];
}

- (void)showEqualizer {
    YTMOfflinePlayerManager *player = YTMOfflinePlayerManager.sharedManager;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Equalizer"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [YTMOfflinePlayerManager.equalizerPresetNames enumerateObjectsUsingBlock:^(NSString *name, NSUInteger index, BOOL *stop) {
        NSString *label = index == player.equalizerPreset ? [@"✓ " stringByAppendingString:name] : name;
        [menu addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            player.equalizerPreset = index;
        }]];
    }];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)showRecommendations {
    YTMOfflinePlayerManager *player = YTMOfflinePlayerManager.sharedManager;
    NSArray<NSString *> *files = [self downloadedAudioFiles] ?: @[];
    NSSet<NSString *> *available = [NSSet setWithArray:files];
    NSDictionary *metadata = [YTMDownloadMetadata allMetadata];
    NSMutableDictionary<NSString *, NSString *> *artists = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *titles = [NSMutableDictionary dictionary];
    for (NSString *file in files) {
        NSString *base = file.stringByDeletingPathExtension;
        NSRange separator = [base rangeOfString:@" - "];
        NSDictionary *entry = [metadata[file] isKindOfClass:NSDictionary.class] ? metadata[file] : nil;
        NSString *artist = [entry[@"author"] isKindOfClass:NSString.class] ? entry[@"author"] :
            (separator.location == NSNotFound ? @"" : [base substringToIndex:separator.location]);
        artists[file] = [artist stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        titles[file] = [entry[@"title"] isKindOfClass:NSString.class] ? entry[@"title"] :
            (separator.location == NSNotFound ? base : [base substringFromIndex:NSMaxRange(separator)]);
    }
    NSMutableArray<NSString *> *recent = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *weights = [NSMutableDictionary dictionary];
    NSArray<NSString *> *history = player.recentlyPlayedFiles;
    [history enumerateObjectsUsingBlock:^(NSString *file, NSUInteger index, BOOL *stop) {
        if (![available containsObject:file]) return;
        [recent addObject:file];
        NSString *artist = artists[file];
        if (artist.length) weights[artist] = @([weights[artist] integerValue] + history.count - index);
    }];
    NSMutableArray<NSString *> *queue = [NSMutableArray array];
    if (recent.count) {
        NSSet *recentFiles = [NSSet setWithArray:recent];
        for (NSString *file in files) if (![recentFiles containsObject:file]) [queue addObject:file];
        [queue sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            NSInteger first = [weights[artists[a]] integerValue];
            NSInteger second = [weights[artists[b]] integerValue];
            if (first != second) return first > second ? NSOrderedAscending : NSOrderedDescending;
            return [titles[a] localizedStandardCompare:titles[b]];
        }];
        [queue addObjectsFromArray:recent.reverseObjectEnumerator.allObjects];
    }
    NSArray<NSString *> *recommendations = [queue subarrayWithRange:NSMakeRange(0, MIN(queue.count, 8))];
    NSString *message = recommendations.count ? @"From your library, based on what you play." : @"Play a downloaded track to get recommendations.";
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"For You" message:message preferredStyle:UIAlertControllerStyleAlert];
    [recommendations enumerateObjectsUsingBlock:^(NSString *file, NSUInteger index, BOOL *stop) {
        NSString *artist = artists[file];
        NSString *label = artist.length ? [NSString stringWithFormat:@"%@ · %@", titles[file], artist] : titles[file];
        [menu addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            player.isShuffleEnabled = NO;
            [player playPlaylist:recommendations startIndex:index];
        }]];
    }];
    [menu addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:menu animated:YES completion:nil];
}

- (UILabel *)libraryLabel:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight style:(UIFontTextStyle)style {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = YTMLayoutFont(self.musicLayout, size, weight, style);
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = UIColor.whiteColor;
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)libraryButton:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = YTMLayoutSurfaceColor(self.musicLayout);
    button.tintColor = UIColor.whiteColor;
    button.layer.cornerRadius = 12;
    YTMSettingsLayout layout = self.musicLayout;
    UIFont *font = YTMLayoutFont(layout, 15, UIFontWeightSemibold, UIFontTextStyleSubheadline);
    UIImageSymbolConfiguration *symbolStyle = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleSubheadline
                                                                                                scale:UIImageSymbolScaleMedium];
    UIImage *icon = symbol ? [UIImage systemImageNamed:symbol withConfiguration:symbolStyle] : nil;
    Class configurationClass = NSClassFromString(@"UIButtonConfiguration");
    if (configurationClass && [button respondsToSelector:@selector(setConfiguration:)]) {
        if (title.length) {
            UIButtonConfiguration *configuration = [configurationClass plainButtonConfiguration];
            configuration.title = title;
            configuration.image = icon;
            configuration.imagePadding = 7;
            configuration.contentInsets = NSDirectionalEdgeInsetsMake(10, 8, 10, 8);
            configuration.baseForegroundColor = UIColor.whiteColor;
            configuration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
                NSMutableDictionary *styled = [attributes mutableCopy];
                styled[NSFontAttributeName] = YTMLayoutFont(layout, 15, UIFontWeightSemibold, UIFontTextStyleSubheadline);
                return styled;
            };
            button.configuration = configuration;
        }
    } else {
#if !defined(MUSIC_ATTEMPT_STANDALONE)
        button.contentEdgeInsets = UIEdgeInsetsMake(10, 8, 10, 8);
#endif
        [button setTitle:icon ? [@" " stringByAppendingString:title] : title forState:UIControlStateNormal];
        [button setImage:icon forState:UIControlStateNormal];
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }
    button.titleLabel.font = font;
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    if (title.length) button.accessibilityLabel = title;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

- (UIImage *)playlistArtwork {
    YTMOfflinePlayerManager *manager = YTMOfflinePlayerManager.sharedManager;
    NSUInteger count = MIN(self.audioFiles.count, 4);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(280, 280)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [YTMLayoutSurfaceColor(self.musicLayout) setFill];
        UIRectFill(CGRectMake(0, 0, 280, 280));
        CGFloat side = count <= 1 ? 280 : 140;
        for (NSUInteger index = 0; index < (count <= 1 ? 1 : 4); index++) {
            UIImage *image = index < count ? [manager artworkForAudioName:self.audioFiles[index]] : [UIImage systemImageNamed:@"music.note"];
            if (image.size.width <= 0 || image.size.height <= 0) continue;
            CGRect tile = CGRectMake((index % 2) * side, (index / 2) * side, side, side);
            CGFloat scale = image.isSymbolImage ? side * 0.36 / MAX(image.size.width, image.size.height)
                                               : side / MIN(image.size.width, image.size.height);
            CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
            CGContextSaveGState(context.CGContext);
            CGContextClipToRect(context.CGContext, tile);
            if (image.isSymbolImage) image = [image imageWithTintColor:YTMSettingsAccentColor()];
            [image drawInRect:CGRectMake(CGRectGetMidX(tile) - size.width / 2, CGRectGetMidY(tile) - size.height / 2, size.width, size.height)];
            CGContextRestoreGState(context.CGContext);
        }
    }];
}

- (UIView *)libraryTile:(NSString *)title artwork:(UIImage *)artwork action:(SEL)action index:(NSInteger)index {
    UIButton *button = [self libraryButton:@"" symbol:nil action:action];
    button.accessibilityLabel = title;
    button.tag = index;
    button.clipsToBounds = YES;

    UIImageView *cover = [[UIImageView alloc] initWithImage:artwork];
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    cover.contentMode = artwork.isSymbolImage ? UIViewContentModeCenter : UIViewContentModeScaleAspectFill;
    cover.tintColor = YTMSettingsAccentColor();
    cover.alpha = artwork.isSymbolImage ? 1 : 0.7;
    [button addSubview:cover];

    UILabel *label = [self libraryLabel:title size:14 weight:UIFontWeightSemibold style:UIFontTextStyleSubheadline];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.backgroundColor = [YTMLayoutBackgroundColor(self.musicLayout) colorWithAlphaComponent:0.92];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    [button addSubview:label];

    if (action == @selector(playRecentDownload:)) {
        UIImage *playIcon = [UIImage systemImageNamed:@"play.circle.fill"
                                    withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:25 weight:UIImageSymbolWeightSemibold]];
        UIImageView *playBadge = [[UIImageView alloc] initWithImage:playIcon];
        playBadge.translatesAutoresizingMaskIntoConstraints = NO;
        playBadge.tintColor = UIColor.whiteColor;
        playBadge.layer.shadowColor = UIColor.blackColor.CGColor;
        playBadge.layer.shadowOpacity = 0.7;
        playBadge.layer.shadowRadius = 3;
        playBadge.layer.shadowOffset = CGSizeMake(0, 1);
        [button addSubview:playBadge];
        [NSLayoutConstraint activateConstraints:@[
            [playBadge.trailingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:-8],
            [playBadge.bottomAnchor constraintEqualToAnchor:cover.bottomAnchor constant:-8],
        ]];
        button.accessibilityLabel = [NSString stringWithFormat:@"Play %@", title];
    }

    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:112],
        [cover.topAnchor constraintEqualToAnchor:button.topAnchor],
        [cover.bottomAnchor constraintEqualToAnchor:label.topAnchor],
        [cover.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [cover.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [label.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [label.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [label.bottomAnchor constraintEqualToAnchor:button.bottomAnchor],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:button.topAnchor constant:54],
        [label.heightAnchor constraintGreaterThanOrEqualToConstant:36],
    ]];
    return button;
}

- (void)rebuildLibraryFeature {
    [self.libraryFeature removeFromSuperview];
    self.libraryFeature = nil;
    if (self.musicLayout == YTMSettingsLayoutSystem) return;

    BOOL home = self.segmentedControl.selectedSegmentIndex == 2;
    self.libraryTitle.text = home ? @"Home" : LOC(@"DOWNLOADS");
    if (!home && !self.selectedPlaylistFilter) {
        [self.view setNeedsLayout];
        return;
    }

    UIStackView *content = [[UIStackView alloc] init];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 12;
    content.layoutMargins = UIEdgeInsetsMake(0, 0, 16, 0);
    content.layoutMarginsRelativeArrangement = YES;
    self.libraryFeature = content;
    [self.tableView.tableHeaderView addSubview:content];

    if (home) {
        [self populateLibraryHome:content];
    } else {
        UIImageView *cover = [[UIImageView alloc] initWithImage:[self playlistArtwork]];
        cover.clipsToBounds = YES;
        cover.layer.cornerRadius = 12;
        cover.contentMode = UIViewContentModeScaleAspectFill;
        UIView *coverFrame = [[UIView alloc] init];
        cover.translatesAutoresizingMaskIntoConstraints = NO;
        [coverFrame addSubview:cover];
        [NSLayoutConstraint activateConstraints:@[
            [cover.topAnchor constraintEqualToAnchor:coverFrame.topAnchor],
            [cover.bottomAnchor constraintEqualToAnchor:coverFrame.bottomAnchor],
            [cover.centerXAnchor constraintEqualToAnchor:coverFrame.centerXAnchor],
            [cover.widthAnchor constraintEqualToConstant:224],
            [cover.heightAnchor constraintEqualToAnchor:cover.widthAnchor],
        ]];

        UIButton *back = [self libraryButton:@"Playlists" symbol:@"chevron.left" action:@selector(showLibraryPlaylists)];
        [content addArrangedSubview:back];
        [content addArrangedSubview:coverFrame];
        UILabel *title = [self libraryLabel:self.selectedPlaylistFilter size:29 weight:UIFontWeightBold style:UIFontTextStyleTitle1];
        title.accessibilityTraits |= UIAccessibilityTraitHeader;
        [content addArrangedSubview:title];
        UILabel *count = [self libraryLabel:[NSString stringWithFormat:@"%lu tracks", (unsigned long)self.audioFiles.count]
                                      size:14 weight:UIFontWeightRegular style:UIFontTextStyleSubheadline];
        count.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.7];
        [content addArrangedSubview:count];

        UIButton *play = [self libraryButton:@"Play" symbol:@"play.fill" action:@selector(playLibraryPlaylist:)];
        play.backgroundColor = YTMSettingsAccentColor();
        play.tintColor = UIColor.blackColor;
        if ([play respondsToSelector:@selector(configuration)] && play.configuration) {
            UIButtonConfiguration *configuration = play.configuration;
            configuration.baseForegroundColor = UIColor.blackColor;
            play.configuration = configuration;
        } else {
            [play setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        }
        UIButton *shuffle = [self libraryButton:@"Shuffle" symbol:@"shuffle" action:@selector(playLibraryPlaylist:)];
        shuffle.tag = 1;
        play.enabled = shuffle.enabled = self.audioFiles.count > 0;
        UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[play, shuffle]];
        actions.distribution = UIStackViewDistributionFillEqually;
        actions.spacing = 10;
        [content addArrangedSubview:actions];
        UIButton *add = [self libraryButton:@"Add" symbol:@"plus" action:@selector(addToOpenPlaylist:)];
        UIButton *sort = [self libraryButton:self.sortPlaylistByTitle ? @"By title" : @"Sort"
                                       symbol:self.sortPlaylistByTitle ? @"textformat.abc" : @"arrow.up.arrow.down"
                                       action:@selector(togglePlaylistSort)];
        sort.accessibilityLabel = @"Sort";
        sort.accessibilityValue = self.sortPlaylistByTitle ? @"By title" : @"Playlist order";
        UIButton *edit = [self libraryButton:@"Edit" symbol:@"pencil" action:@selector(editOpenPlaylist:)];
        UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[add, sort, edit]];
        tools.distribution = UIStackViewDistributionFillEqually;
        tools.spacing = 8;
        [content addArrangedSubview:tools];
    }
    [self.view setNeedsLayout];
}

- (void)populateLibraryHome:(UIStackView *)content {
    NSMutableArray<UIView *> *tiles = [NSMutableArray array];
    [tiles addObject:[self libraryTile:@"My Tracks" artwork:[UIImage systemImageNamed:@"music.note"]
                                  action:@selector(showLibraryTracks) index:0]];
    [tiles addObject:[self libraryTile:@"Playlists" artwork:[UIImage systemImageNamed:@"music.note.list"]
                                  action:@selector(showLibraryPlaylists) index:0]];
    NSArray<NSString *> *playlists = [YTMDownloadMetadata allPlaylists];
    self.homePlaylists = [playlists subarrayWithRange:NSMakeRange(0, MIN(playlists.count, 4))];
    YTMOfflinePlayerManager *manager = YTMOfflinePlayerManager.sharedManager;
    for (NSUInteger index = 0; index < self.homePlaylists.count; index++) {
        NSString *playlist = self.homePlaylists[index];
        NSString *first = [YTMDownloadMetadata tracksForPlaylist:playlist].firstObject;
        UIImage *cover = first ? [manager artworkForAudioName:first] : [UIImage systemImageNamed:@"music.note.list"];
        [tiles addObject:[self libraryTile:playlist artwork:cover action:@selector(openHomePlaylist:) index:index]];
    }

    NSUInteger columns = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory) ? 2 : 3;
    if (tiles.count == 2) columns = 2;
    for (NSUInteger index = 0; index < tiles.count; index += columns) {
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:
            [tiles subarrayWithRange:NSMakeRange(index, MIN(columns, tiles.count - index))]];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 10;
        while (row.arrangedSubviews.count < columns) [row addArrangedSubview:[[UIView alloc] init]];
        [content addArrangedSubview:row];
    }

    [content addArrangedSubview:[self libraryButton:@"Add music" symbol:@"folder.badge.plus" action:@selector(showMusicSources:)]];
    [content addArrangedSubview:[self libraryButton:@"For You" symbol:@"music.note.list" action:@selector(showRecommendations)]];
    [content addArrangedSubview:[self libraryButton:@"Equalizer" symbol:@"slider.horizontal.3" action:@selector(showEqualizer)]];
    UILabel *heading = [self libraryLabel:@"Recently played" size:23 weight:UIFontWeightBold style:UIFontTextStyleTitle2];
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    [content setCustomSpacing:24 afterView:content.arrangedSubviews.lastObject];
    [content addArrangedSubview:heading];

    NSSet *available = [NSSet setWithArray:self.audioFiles ?: @[]];
    NSMutableArray<NSString *> *recent = [NSMutableArray array];
    for (NSString *file in manager.recentlyPlayedFiles) {
        if ([available containsObject:file]) [recent addObject:file];
        if (recent.count == 8) break;
    }
    self.homeRecentFiles = recent;
    if (!recent.count) {
        UILabel *empty = [self libraryLabel:@"Tracks you play from Downloads will appear here." size:15
                                     weight:UIFontWeightRegular style:UIFontTextStyleBody];
        empty.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.7];
        [content addArrangedSubview:empty];
        if (self.audioFiles.count) {
            [content addArrangedSubview:[self libraryButton:@"Shuffle your downloads" symbol:@"shuffle" action:@selector(shuffleDownloads)]];
        }
        return;
    }

    UIScrollView *shelf = [[UIScrollView alloc] init];
    shelf.showsHorizontalScrollIndicator = NO;
    UIStackView *row = [[UIStackView alloc] init];
    row.spacing = 12;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [shelf addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:shelf.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:shelf.frameLayoutGuide.heightAnchor],
        [shelf.heightAnchor constraintEqualToConstant:180],
    ]];
    for (NSUInteger index = 0; index < recent.count; index++) {
        NSString *file = recent[index];
        UIView *tile = [self libraryTile:[self displayTitleForFile:file] artwork:[manager artworkForAudioName:file]
                                   action:@selector(playRecentDownload:) index:index];
        [tile.widthAnchor constraintEqualToConstant:146].active = YES;
        [row addArrangedSubview:tile];
    }
    [content addArrangedSubview:shelf];

    UIButton *mix = [self libraryButton:@"Shuffle your downloads" symbol:@"shuffle" action:@selector(shuffleDownloads)];
    [content addArrangedSubview:mix];
}

- (void)showLibraryTracks {
    self.segmentedControl.selectedSegmentIndex = 0;
    [self segmentChanged:self.segmentedControl];
}

- (void)showLibraryPlaylists {
    self.segmentedControl.selectedSegmentIndex = 1;
    [self segmentChanged:self.segmentedControl];
}

- (void)openPlaylist:(NSString *)name {
    self.segmentedControl.selectedSegmentIndex = 0;
    self.selectedPlaylistFilter = name;
    self.sortPlaylistByTitle = NO;
    self.isSelectingAudioFiles = NO;
    [self.selectedAudioFiles removeAllObjects];
    [self updateDeleteSelectionButton];
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (void)openHomePlaylist:(UIButton *)button {
    if ((NSUInteger)button.tag < self.homePlaylists.count) [self openPlaylist:self.homePlaylists[button.tag]];
}

- (void)togglePlaylistSort {
    self.sortPlaylistByTitle = !self.sortPlaylistByTitle;
    [self refreshAudioFiles];
    [self rebuildLibraryFeature];
    [self.tableView reloadData];
}

- (void)addToOpenPlaylist:(UIButton *)sender {
    NSString *playlist = self.selectedPlaylistFilter;
    NSSet *existing = [NSSet setWithArray:self.audioFiles ?: @[]];
    NSMutableArray<NSString *> *available = [NSMutableArray array];
    for (NSString *file in [self downloadedAudioFiles]) {
        if (![existing containsObject:file]) [available addObject:file];
    }

    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"Add tracks"
                                                                     message:available.count ? nil : @"All downloaded tracks are already in this playlist."
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *file in available) {
        [picker addAction:[UIAlertAction actionWithTitle:[self displayTitleForFile:file] style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [YTMDownloadMetadata addTrack:file toPlaylist:playlist];
            [self reloadData];
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)editOpenPlaylist:(UIButton *)sender {
    NSString *playlist = self.selectedPlaylistFilter;
    UIAlertController *editor = [UIAlertController alertControllerWithTitle:@"Edit playlist"
                                                                     message:@"Swipe a track to remove it from this playlist."
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    [editor addAction:[UIAlertAction actionWithTitle:@"Delete playlist" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        [YTMDownloadMetadata deletePlaylistNamed:playlist];
        [self showLibraryPlaylists];
    }]];
    [editor addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    editor.popoverPresentationController.sourceView = sender;
    editor.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)startLibraryPlaybackAtIndex:(NSUInteger)index shuffle:(BOOL)shuffle {
    if (index >= self.audioFiles.count) return;
    YTMOfflinePlayerManager *manager = YTMOfflinePlayerManager.sharedManager;
    manager.isShuffleEnabled = shuffle;
    [manager playPlaylist:self.audioFiles startIndex:index];
    YTMOfflinePlayerViewController *player = [[YTMOfflinePlayerViewController alloc] init];
    player.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:player animated:YES completion:nil];
}

- (void)playRecentDownload:(UIButton *)button {
    if ((NSUInteger)button.tag >= self.homeRecentFiles.count) return;
    NSUInteger index = [self.audioFiles indexOfObject:self.homeRecentFiles[button.tag]];
    [self startLibraryPlaybackAtIndex:index shuffle:NO];
}

- (void)playLibraryPlaylist:(UIButton *)button {
    if (!self.audioFiles.count) return;
    BOOL shuffle = button.tag == 1;
    NSUInteger index = shuffle ? arc4random_uniform((uint32_t)self.audioFiles.count) : 0;
    [self startLibraryPlaybackAtIndex:index shuffle:shuffle];
}

- (void)shuffleDownloads {
    if (!self.audioFiles.count) return;
    [self startLibraryPlaybackAtIndex:arc4random_uniform((uint32_t)self.audioFiles.count) shuffle:YES];
}

#pragma mark - Table view stuff

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.segmentedControl.selectedSegmentIndex == 0) {
        if (self.selectedPlaylistFilter && self.musicLayout != YTMSettingsLayoutSystem) return nil;
        if (self.selectedPlaylistFilter) {
            if (self.musicLayout != YTMSettingsLayoutSystem && section != 0) return nil;
            return [NSString stringWithFormat:@"Playlist: %@", self.selectedPlaylistFilter];
        }
        return self.musicLayout == YTMSettingsLayoutSystem ? @"\n" : nil;
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.segmentedControl.selectedSegmentIndex == 0) {
        if (indexPath.section == 1 && self.audioFiles.count == 0) {
            return 0;
        }
    }
    if (self.musicLayout != YTMSettingsLayoutSystem) {
        CGFloat title = YTMLayoutFont(self.musicLayout, 17, UIFontWeightSemibold, UIFontTextStyleBody).lineHeight;
        CGFloat detail = YTMLayoutFont(self.musicLayout, 13, UIFontWeightRegular, UIFontTextStyleFootnote).lineHeight;
        return MAX(68, ceil(title + detail) + 18);
    }
    return UITableViewAutomaticDimension;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.segmentedControl.selectedSegmentIndex == 2 ? 0 : 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.segmentedControl.selectedSegmentIndex == 0) {
        if (section == 0) return self.audioFiles.count;
        return (self.selectedPlaylistFilter != nil) ? 1 : 2;
    } else {
        if (section == 0) return 1; // Create Playlist
        return [YTMDownloadMetadata allPlaylists].count;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Cell"];
    }

    cell.backgroundColor = [UIColor colorWithRed:20/255.0 green:20/255.0 blue:20/255.0 alpha:1.0];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.detailTextLabel.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.6];
    BOOL customLayout = self.musicLayout != YTMSettingsLayoutSystem;
    UIColor *accent = customLayout ? YTMSettingsAccentColor() : UIColor.systemRedColor;
    if (customLayout) {
        cell.backgroundColor = YTMLayoutBackgroundColor(self.musicLayout);
        cell.textLabel.font = YTMLayoutFont(self.musicLayout, 17, UIFontWeightSemibold, UIFontTextStyleBody);
        cell.detailTextLabel.font = YTMLayoutFont(self.musicLayout, 13, UIFontWeightRegular, UIFontTextStyleFootnote);
    }
    cell.imageView.image = nil;
    cell.imageView.tintColor = accent;
    cell.accessoryType = UITableViewCellAccessoryNone;

    if (self.segmentedControl.selectedSegmentIndex == 0) {
        // Tracks view
        if (indexPath.section == 0) {
            NSString *fileName = self.audioFiles[indexPath.row];
            NSString *cleanName = [fileName stringByDeletingPathExtension];
            NSArray *components = [cleanName componentsSeparatedByString:@" - "];

            if (components.count >= 2) {
                cell.textLabel.text = [[components subarrayWithRange:NSMakeRange(1, components.count - 1)] componentsJoinedByString:@" - "];
                cell.detailTextLabel.text = components[0];
            } else {
                cell.textLabel.text = cleanName;
                cell.detailTextLabel.text = @"Offline Track";
            }

            UIImage *thumbnail = [self.trackThumbnails objectForKey:fileName];
            UIImage *artwork = thumbnail ?: [[YTMOfflinePlayerManager sharedManager] artworkForAudioName:fileName];
            if (!thumbnail && customLayout && artwork.size.width > 0 && artwork.size.height > 0) {
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(50, 50)];
                artwork = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                    [YTMLayoutSurfaceColor(self.musicLayout) setFill];
                    UIRectFill(CGRectMake(0, 0, 50, 50));
                    CGFloat scale = artwork.isSymbolImage ? 22 / MAX(artwork.size.width, artwork.size.height)
                                                         : 50 / MIN(artwork.size.width, artwork.size.height);
                    CGSize size = CGSizeMake(artwork.size.width * scale, artwork.size.height * scale);
                    UIImage *image = artwork.isSymbolImage ? [artwork imageWithTintColor:accent] : artwork;
                    [image drawInRect:CGRectMake((50 - size.width) / 2, (50 - size.height) / 2, size.width, size.height)];
                }];
                if (artwork) [self.trackThumbnails setObject:artwork forKey:fileName];
            }
            cell.imageView.image = artwork;
            cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
            cell.imageView.clipsToBounds = YES;
            cell.imageView.layer.cornerRadius = 6;

            YTMOfflinePlayerManager *manager = [YTMOfflinePlayerManager sharedManager];
            BOOL isCurrentPlaying = [manager.currentFileName isEqualToString:fileName] && manager.isPlaying;
            BOOL isSelectedForDeletion = [self.selectedAudioFiles containsObject:fileName];
            cell.selectionStyle = self.isSelectingAudioFiles ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleDefault;

            if (self.isSelectingAudioFiles) {
                cell.textLabel.textColor = [UIColor whiteColor];
                cell.detailTextLabel.text = components.count >= 2 ? components[0] : @"Offline Track";
                cell.accessoryView = nil;
                cell.accessoryType = isSelectedForDeletion ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
                cell.tintColor = [UIColor systemRedColor];
            } else if (isCurrentPlaying) {
                cell.textLabel.textColor = accent;
                if (!customLayout) {
                    cell.detailTextLabel.text = [NSString stringWithFormat:@"▶ NOW PLAYING • %@", cell.detailTextLabel.text ?: @"Offline Track"];
                }
                UIImageView *playingBadge = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.wave.3.fill"]];
                playingBadge.tintColor = accent;
                playingBadge.frame = CGRectMake(0, 0, 24, 24);
                cell.accessoryView = playingBadge;
                cell.accessoryType = UITableViewCellAccessoryNone;
            } else {
                cell.textLabel.textColor = [UIColor whiteColor];
                cell.accessoryType = UITableViewCellAccessoryNone;
                UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
                addBtn.frame = CGRectMake(0, 0, 36, 36);
                [addBtn setImage:[UIImage systemImageNamed:customLayout ? @"ellipsis.circle" : @"plus.circle.fill"] forState:UIControlStateNormal];
                addBtn.tintColor = accent;
                addBtn.accessibilityLabel = @"Add to playlist";
                addBtn.tag = indexPath.row;
                [addBtn addTarget:self action:@selector(didTapAddTrackToPlaylistButton:) forControlEvents:UIControlEventTouchUpInside];
                cell.accessoryView = addBtn;
            }
        }

        if (indexPath.section == 1) {
            cell.imageView.image = nil;
            cell.accessoryView = nil;
            if (self.selectedPlaylistFilter != nil) {
                cell.textLabel.text = @"Show All Downloads";
                cell.textLabel.textColor = [UIColor systemBlueColor];
                cell.detailTextLabel.text = nil;
            } else {
                if (indexPath.row == 0) {
                    NSString *shareTitle = LOC(@"SHARE_ALL");
                    if ([shareTitle isEqualToString:@"SHARE_ALL"]) shareTitle = @"Share All Audios";
                    cell.textLabel.text = shareTitle;
                    cell.textLabel.textColor = [UIColor systemBlueColor];
                    cell.detailTextLabel.text = nil;
                } else if (indexPath.row == 1) {
                    NSString *delTitle = LOC(@"DELETE_ALL");
                    if ([delTitle isEqualToString:@"DELETE_ALL"]) delTitle = @"Delete All Downloads";
                    cell.textLabel.text = delTitle;
                    cell.textLabel.textColor = [UIColor systemRedColor];
                    cell.detailTextLabel.text = nil;
                }
            }
        }
    } else {
        // Playlists view
        cell.accessoryView = nil;
        if (indexPath.section == 0) {
            cell.textLabel.text = @"+ Create New Playlist";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.detailTextLabel.text = nil;
            cell.imageView.image = [UIImage systemImageNamed:@"plus.circle.fill"];
            cell.imageView.tintColor = [UIColor systemBlueColor];
        } else {
            NSArray *playlists = [YTMDownloadMetadata allPlaylists];
            if (indexPath.row < playlists.count) {
                NSString *pName = playlists[indexPath.row];
                NSArray *tracks = [YTMDownloadMetadata tracksForPlaylist:pName];
                cell.textLabel.text = pName;
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu tracks", (unsigned long)tracks.count];
                cell.imageView.image = [UIImage systemImageNamed:@"music.note.list"];
                cell.imageView.tintColor = [UIColor redColor];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
        }
    }

    return cell;
}

- (void)didTapAddTrackToPlaylistButton:(UIButton *)sender {
    if (sender.tag < self.audioFiles.count) {
        NSString *fileName = self.audioFiles[sender.tag];
        [self showAddToPlaylistSheetForFile:fileName];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (self.segmentedControl.selectedSegmentIndex == 0) {
        if (indexPath.section == 0) {
            if (indexPath.row >= self.audioFiles.count) return;

            NSString *fileName = self.audioFiles[indexPath.row];
            if (self.isSelectingAudioFiles) {
                if ([self.selectedAudioFiles containsObject:fileName]) {
                    [self.selectedAudioFiles removeObject:fileName];
                } else {
                    [self.selectedAudioFiles addObject:fileName];
                }
                [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
                return;
            }

#if defined(MUSIC_ATTEMPT_STANDALONE)
            [self startLibraryPlaybackAtIndex:indexPath.row shuffle:NO];
#else
            NSString *videoId = [YTMDownloadMetadata videoIdForFileName:fileName];
            if (!videoId.length || (self.selectedPlaylistFilter && self.musicLayout != YTMSettingsLayoutSystem)) {
                [self startLibraryPlaybackAtIndex:indexPath.row shuffle:NO];
                return;
            }

            YTMOfflinePlayerManager *manager = [YTMOfflinePlayerManager sharedManager];

            // If a song is currently playing, DO NOT change or restart the song! Just open the player!
            if (manager.isPlaying) {
                YTMOfflinePlayerViewController *playerVC = [[YTMOfflinePlayerViewController alloc] init];
                playerVC.modalPresentationStyle = UIModalPresentationFullScreen;
                [self presentViewController:playerVC animated:YES completion:nil];
                return;
            }

            [UIViewController ytm_playVideoWithID:videoId fromSender:[tableView cellForRowAtIndexPath:indexPath]];

            [[YTMOfflinePlayerManager sharedManager] playPlaylist:self.audioFiles startIndex:indexPath.row];
            if (self.miniPlayerView) {
                [self.miniPlayerView updateState];
            }

            YTMOfflinePlayerViewController *playerVC = [[YTMOfflinePlayerViewController alloc] init];
            playerVC.modalPresentationStyle = UIModalPresentationFullScreen;
            [self presentViewController:playerVC animated:YES completion:nil];
#endif
        }

        if (indexPath.section == 1) {
            if (self.selectedPlaylistFilter != nil) {
                self.selectedPlaylistFilter = nil;
                [self updateDeleteSelectionButton];
                [self rebuildLibraryFeature];
                [self refreshAudioFiles];
                [self.tableView reloadData];
            } else {
                if (indexPath.row == 0) {
                    [self shareAll:indexPath];
                } else if (indexPath.row == 1) {
                    [self removeAll];
                }
            }
        }
    } else {
        // Playlists section tap
        if (indexPath.section == 0) {
            [self promptCreatePlaylist];
        } else {
            NSArray *playlists = [YTMDownloadMetadata allPlaylists];
            if (indexPath.row < playlists.count) {
                NSString *pName = playlists[indexPath.row];
                if (self.musicLayout == YTMSettingsLayoutSystem) {
                    [self showPlaylistActionSheetForName:pName];
                } else {
                    [self openPlaylist:pName];
                }
            }
        }
    }
}

#pragma mark - Context Actions & Swipe

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.isSelectingAudioFiles || indexPath.section != 0) return nil;

    if (self.segmentedControl.selectedSegmentIndex == 0) {
        if (indexPath.row >= self.audioFiles.count) return nil;
        NSString *fileName = self.audioFiles[indexPath.row];
        if (self.selectedPlaylistFilter && self.musicLayout != YTMSettingsLayoutSystem) {
            NSString *playlist = self.selectedPlaylistFilter;
            UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                title:@"Remove from playlist" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                [YTMDownloadMetadata removeTrack:fileName fromPlaylist:playlist];
                completion(YES);
                [self reloadData];
            }];
            return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
        }

        UIContextualAction *deleteAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:LOC(@"DELETE") handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self showDeleteAlertForFile:fileName indexPath:indexPath];
            completionHandler(YES);
        }];

        UIContextualAction *addPlaylistAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"+ Playlist" handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self showAddToPlaylistSheetForFile:fileName];
            completionHandler(YES);
        }];
        addPlaylistAction.backgroundColor = [UIColor systemBlueColor];

        return [UISwipeActionsConfiguration configurationWithActions:@[deleteAction, addPlaylistAction]];
    } else {
        NSArray *playlists = [YTMDownloadMetadata allPlaylists];
        if (indexPath.row < playlists.count) {
            NSString *pName = playlists[indexPath.row];
            UIContextualAction *deleteP = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:LOC(@"DELETE") handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
                [YTMDownloadMetadata deletePlaylistNamed:pName];
                [self.tableView reloadData];
                completionHandler(YES);
            }];
            return [UISwipeActionsConfiguration configurationWithActions:@[deleteP]];
        }
    }

    return nil;
}

#pragma mark - Playlist Management Helpers

- (void)promptCreatePlaylist {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"New Playlist" message:@"Enter a name for the new playlist:" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"Playlist Name";
    }];
    
    UIAlertAction *create = [UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UITextField *tf = alert.textFields.firstObject;
        NSString *name = [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length > 0) {
            [YTMDownloadMetadata createPlaylistNamed:name];
            [self.tableView reloadData];
        }
    }];
    
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil];
    [alert addAction:cancel];
    [alert addAction:create];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showAddToPlaylistSheetForFile:(NSString *)fileName {
    NSArray *playlists = [YTMDownloadMetadata allPlaylists];
    
    NSString *cleanTitle = [fileName stringByDeletingPathExtension];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Add to Playlist" message:cleanTitle preferredStyle:UIAlertControllerStyleActionSheet];
    
    [sheet addAction:[UIAlertAction actionWithTitle:@"+ Create New Playlist" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [self promptCreatePlaylist];
    }]];
    
    for (NSString *pName in playlists) {
        [sheet addAction:[UIAlertAction actionWithTitle:pName style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [YTMDownloadMetadata addTrack:fileName toPlaylist:pName];
            
            UIAlertController *toast = [UIAlertController alertControllerWithTitle:@"Added to Playlist" message:[NSString stringWithFormat:@"'%@' added to %@", cleanTitle, pName] preferredStyle:UIAlertControllerStyleAlert];
            [toast addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:toast animated:YES completion:nil];
        }]];
    }
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.tableView.bounds), CGRectGetMidY(self.tableView.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showPlaylistActionSheetForName:(NSString *)pName {
    NSArray *tracks = [YTMDownloadMetadata tracksForPlaylist:pName];
    
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:pName message:[NSString stringWithFormat:@"%lu tracks", (unsigned long)tracks.count] preferredStyle:UIAlertControllerStyleActionSheet];
    
    [sheet addAction:[UIAlertAction actionWithTitle:@"Play Playlist" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        if (tracks.count > 0) {
            [YTMOfflinePlayerManager sharedManager].isShuffleEnabled = NO;
            [[YTMOfflinePlayerManager sharedManager] playPlaylist:tracks startIndex:0];
            if (self.miniPlayerView) [self.miniPlayerView updateState];
            
            YTMOfflinePlayerViewController *playerVC = [[YTMOfflinePlayerViewController alloc] init];
            playerVC.modalPresentationStyle = UIModalPresentationFullScreen;
            [self presentViewController:playerVC animated:YES completion:nil];
        }
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:@"Shuffle Playlist" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        if (tracks.count > 0) {
            [YTMOfflinePlayerManager sharedManager].isShuffleEnabled = YES;
            [[YTMOfflinePlayerManager sharedManager] playPlaylist:tracks startIndex:0];
            if (self.miniPlayerView) [self.miniPlayerView updateState];
            
            YTMOfflinePlayerViewController *playerVC = [[YTMOfflinePlayerViewController alloc] init];
            playerVC.modalPresentationStyle = UIModalPresentationFullScreen;
            [self presentViewController:playerVC animated:YES completion:nil];
        }
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:@"View Tracks" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self openPlaylist:pName];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:@"Delete Playlist" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [YTMDownloadMetadata deletePlaylistNamed:pName];
        [self.tableView reloadData];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.tableView.bounds), CGRectGetMidY(self.tableView.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Delete & Share Alerts

- (void)showDeleteAlertForFile:(NSString *)fileName indexPath:(NSIndexPath *)indexPath {
    void (^deleteBlock)(void) = ^{
        NSURL *directory = [YTMOfflinePlayerManager.sharedManager downloadsDirectoryURL];
        NSURL *fileURL = [directory URLByAppendingPathComponent:fileName];
        NSURL *artworkURL = [directory URLByAppendingPathComponent:[fileName.stringByDeletingPathExtension stringByAppendingPathExtension:@"png"]];

        [[NSFileManager defaultManager] removeItemAtURL:fileURL error:nil];
        [[NSFileManager defaultManager] removeItemAtURL:artworkURL error:nil];

        [YTMDownloadMetadata removeMetadataForFileName:fileName];

        if (indexPath.row < self.audioFiles.count) {
            [self.audioFiles removeObjectAtIndex:indexPath.row];
            [self.tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
        } else {
            [self refreshAudioFiles];
            [self.tableView reloadData];
        }
        [self maybeShowEmptyState];
    };

#if !defined(MUSIC_ATTEMPT_STANDALONE)
    Class alertClass = NSClassFromString(@"YTAlertView");
    if (alertClass && [alertClass respondsToSelector:@selector(confirmationDialogWithActionHandler:actionTitle:)]) {
        SEL sel = @selector(confirmationDialogWithActionHandler:actionTitle:);
        IMP imp = [alertClass methodForSelector:sel];
        id (*func)(id, SEL, id, id) = (id (*)(id, SEL, id, id))imp;
        YTAlertView *alertView = func(alertClass, sel, deleteBlock, LOC(@"DELETE"));
        alertView.title = @"YTMusicUltimate";
        alertView.subtitle = [NSString stringWithFormat:LOC(@"DELETE_MESSAGE"), [fileName stringByDeletingPathExtension]];
        [alertView show];
        return;
    }
#endif
    {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Delete File" message:[fileName stringByDeletingPathExtension] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"DELETE") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            deleteBlock();
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)shareAll:(NSIndexPath *)indexPath {
    NSMutableArray *fileURLs = [NSMutableArray array];

    for (NSString *fileName in self.audioFiles) {
        NSURL *fileURL = [YTMOfflinePlayerManager.sharedManager fileURLForAudioName:fileName];
        [fileURLs addObject:fileURL];
    }

    UIActivityViewController *activityViewController = [[UIActivityViewController alloc] initWithActivityItems:fileURLs applicationActivities:nil];
    activityViewController.popoverPresentationController.sourceView = self.tableView;
    activityViewController.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:indexPath];
    [self presentViewController:activityViewController animated:YES completion:nil];
}

- (void)removeAll {
    void (^removeAllBlock)(void) = ^{
        NSURL *downloadsURL = [YTMOfflinePlayerManager.sharedManager downloadsDirectoryURL];

        NSError *error;
        NSArray *allFiles = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:downloadsURL.path error:&error];

        for (NSString *fileName in allFiles) {
            NSURL *fileURL = [downloadsURL URLByAppendingPathComponent:fileName];
            [[NSFileManager defaultManager] removeItemAtURL:fileURL error:nil];
            [YTMDownloadMetadata removeMetadataForFileName:fileName];
        }

        [self.audioFiles removeAllObjects];
        [self.tableView reloadData];
        [self maybeShowEmptyState];
    };

#if !defined(MUSIC_ATTEMPT_STANDALONE)
    Class alertClass = NSClassFromString(@"YTAlertView");
    if (alertClass && [alertClass respondsToSelector:@selector(confirmationDialogWithActionHandler:actionTitle:)]) {
        SEL sel = @selector(confirmationDialogWithActionHandler:actionTitle:);
        IMP imp = [alertClass methodForSelector:sel];
        id (*func)(id, SEL, id, id) = (id (*)(id, SEL, id, id))imp;
        YTAlertView *alertView = func(alertClass, sel, removeAllBlock, LOC(@"DELETE_ALL"));
        alertView.title = @"YTMusicUltimate";
        alertView.subtitle = LOC(@"DELETE_ALL_MESSAGE");
        [alertView show];
        return;
    }
#endif
    {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Delete All" message:@"Are you sure you want to delete all downloaded files?" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"DELETE_ALL") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            removeAllBlock();
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

@end
