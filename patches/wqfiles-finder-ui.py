#!/usr/bin/env python3
# WQFiles Finder-style redesign (GPL-3.0, same license as WQFiles).
# Layout, colors, cards, navigation and tab bar restyled in a modern
# Finder-inspired language; functionality untouched.
import pathlib, sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")

def patch(name, pairs):
    p = root / name
    s = p.read_text()
    for old, new in pairs:
        assert s.count(old) == 1, f"{name} anchor: {old[:70]!r} count={s.count(old)}"
        s = s.replace(old, new)
    p.write_text(s)
    print(f"{name}: {len(pairs)} replacements")

# --- Accent: Finder blue everywhere (nav, tabs, buttons, hero tint) ---
patch("WQTheme.m", [
    ("""UIColor *wq_theme_accent(void)
{
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        WQTheme *theme = wq_active_theme();
        UIColor *accent = [theme appearanceDark:traits.userInterfaceStyle == UIUserInterfaceStyleDark].accent;
        return accent ?: [UIColor colorWithRed:0.37 green:0.50 blue:1.0 alpha:1.0];
    }];
}""",
     """UIColor *wq_theme_accent(void)
{
    // Finder redesign: one Finder blue accent in light and dark.
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.30 green:0.66 blue:1.00 alpha:1.0]
            : [UIColor colorWithRed:0.04 green:0.50 blue:0.96 alpha:1.0];
    }];
}"""),
])

# --- Background palette: pale Finder blue (light) / deep navy (dark) ---
patch("WQUI.m", [
    ("""        p.baseTop = [UIColor colorWithRed:0.024 green:0.033 blue:0.062 alpha:1];
        p.baseBottom = [UIColor colorWithRed:0.043 green:0.063 blue:0.125 alpha:1];
        p.glows = @[[UIColor colorWithRed:0.30 green:0.42 blue:0.95 alpha:0.62], [UIColor colorWithRed:0.55 green:0.36 blue:0.95 alpha:0.48],
                    [UIColor colorWithRed:0.12 green:0.76 blue:0.66 alpha:0.32], [UIColor colorWithRed:0.95 green:0.34 blue:0.60 alpha:0.22]];""",
     """        p.baseTop = [UIColor colorWithRed:0.035 green:0.075 blue:0.150 alpha:1];
        p.baseBottom = [UIColor colorWithRed:0.020 green:0.045 blue:0.100 alpha:1];
        p.glows = @[[UIColor colorWithRed:0.10 green:0.45 blue:0.98 alpha:0.55], [UIColor colorWithRed:0.05 green:0.65 blue:0.95 alpha:0.40],
                    [UIColor colorWithRed:0.10 green:0.75 blue:0.85 alpha:0.28], [UIColor colorWithRed:0.20 green:0.35 blue:0.90 alpha:0.30]];"""),
    ("""        p.baseTop = [UIColor colorWithRed:0.92 green:0.95 blue:1.0 alpha:1];
        p.baseBottom = [UIColor colorWithRed:0.86 green:0.91 blue:1.0 alpha:1];
        p.glows = @[[UIColor colorWithRed:0.56 green:0.69 blue:1.0 alpha:0.48], [UIColor colorWithRed:0.78 green:0.65 blue:1.0 alpha:0.38],
                    [UIColor colorWithRed:0.52 green:0.92 blue:0.84 alpha:0.30], [UIColor colorWithRed:1.0 green:0.72 blue:0.84 alpha:0.24]];""",
     """        p.baseTop = [UIColor colorWithRed:0.965 green:0.982 blue:1.0 alpha:1];
        p.baseBottom = [UIColor colorWithRed:0.875 green:0.930 blue:1.0 alpha:1];
        p.glows = @[[UIColor colorWithRed:0.45 green:0.72 blue:1.0 alpha:0.50], [UIColor colorWithRed:0.55 green:0.85 blue:1.0 alpha:0.42],
                    [UIColor colorWithRed:0.65 green:0.92 blue:1.0 alpha:0.34], [UIColor colorWithRed:0.75 green:0.88 blue:1.0 alpha:0.30]];"""),
])

patch("main.m", [
    # Icon tones: one Finder blue family instead of rainbow tiles.
    ("""    if ([tone isEqualToString:@"violet"]) return @[[UIColor colorWithRed:0.71 green:0.61 blue:1.00 alpha:1], [UIColor colorWithRed:0.43 green:0.31 blue:0.91 alpha:1]];
    if ([tone isEqualToString:@"mint"])   return @[[UIColor colorWithRed:0.38 green:0.92 blue:0.80 alpha:1], [UIColor colorWithRed:0.04 green:0.67 blue:0.55 alpha:1]];
    if ([tone isEqualToString:@"amber"])  return @[[UIColor colorWithRed:1.00 green:0.84 blue:0.54 alpha:1], [UIColor colorWithRed:0.88 green:0.55 blue:0.09 alpha:1]];
    if ([tone isEqualToString:@"pink"])   return @[[UIColor colorWithRed:1.00 green:0.62 blue:0.80 alpha:1], [UIColor colorWithRed:0.87 green:0.23 blue:0.53 alpha:1]];
    if ([tone isEqualToString:@"sky"])    return @[[UIColor colorWithRed:0.54 green:0.85 blue:1.00 alpha:1], [UIColor colorWithRed:0.17 green:0.58 blue:0.91 alpha:1]];
    if ([tone isEqualToString:@"orange"]) return @[[UIColor colorWithRed:1.00 green:0.73 blue:0.49 alpha:1], [UIColor colorWithRed:0.89 green:0.42 blue:0.12 alpha:1]];
    if ([tone isEqualToString:@"indigo"]) return @[[UIColor colorWithRed:0.55 green:0.55 blue:1.00 alpha:1], [UIColor colorWithRed:0.26 green:0.25 blue:0.79 alpha:1]];
    if ([tone isEqualToString:@"gray"])   return @[[UIColor colorWithRed:0.67 green:0.71 blue:0.80 alpha:1], [UIColor colorWithRed:0.35 green:0.40 blue:0.49 alpha:1]];
    return @[[UIColor colorWithRed:0.50 green:0.65 blue:1.00 alpha:1], [UIColor colorWithRed:0.24 green:0.38 blue:0.90 alpha:1]];""",
     """    // Finder redesign: every tile stays in the Finder blue family.
    if ([tone isEqualToString:@"violet"]) return @[[UIColor colorWithRed:0.45 green:0.62 blue:1.00 alpha:1], [UIColor colorWithRed:0.16 green:0.38 blue:0.92 alpha:1]];
    if ([tone isEqualToString:@"mint"])   return @[[UIColor colorWithRed:0.35 green:0.85 blue:0.95 alpha:1], [UIColor colorWithRed:0.02 green:0.58 blue:0.85 alpha:1]];
    if ([tone isEqualToString:@"amber"])  return @[[UIColor colorWithRed:0.55 green:0.80 blue:1.00 alpha:1], [UIColor colorWithRed:0.10 green:0.52 blue:0.95 alpha:1]];
    if ([tone isEqualToString:@"pink"])   return @[[UIColor colorWithRed:0.62 green:0.78 blue:1.00 alpha:1], [UIColor colorWithRed:0.20 green:0.45 blue:0.96 alpha:1]];
    if ([tone isEqualToString:@"sky"])    return @[[UIColor colorWithRed:0.54 green:0.85 blue:1.00 alpha:1], [UIColor colorWithRed:0.05 green:0.55 blue:0.97 alpha:1]];
    if ([tone isEqualToString:@"orange"]) return @[[UIColor colorWithRed:0.50 green:0.78 blue:1.00 alpha:1], [UIColor colorWithRed:0.06 green:0.48 blue:0.94 alpha:1]];
    if ([tone isEqualToString:@"indigo"]) return @[[UIColor colorWithRed:0.42 green:0.60 blue:1.00 alpha:1], [UIColor colorWithRed:0.12 green:0.34 blue:0.90 alpha:1]];
    if ([tone isEqualToString:@"gray"])   return @[[UIColor colorWithRed:0.62 green:0.74 blue:0.92 alpha:1], [UIColor colorWithRed:0.28 green:0.45 blue:0.72 alpha:1]];
    return @[[UIColor colorWithRed:0.50 green:0.75 blue:1.00 alpha:1], [UIColor colorWithRed:0.04 green:0.50 blue:0.96 alpha:1]];"""),

    # Cards: larger radius, soft shadow, bigger icon tile and type.
    ("""        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.layer.cornerRadius = compact ? 20 : 24;
        self.layer.cornerCurve = kCACornerCurveContinuous;

        _layout = wq_home_layout();""",
     """        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.layer.cornerRadius = compact ? 24 : 28;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.shadowColor = [UIColor colorWithRed:0.04 green:0.30 blue:0.75 alpha:1].CGColor;
        self.layer.shadowOpacity = 0.14;
        self.layer.shadowRadius = 14;
        self.layer.shadowOffset = CGSizeMake(0, 6);

        _layout = wq_home_layout();"""),
    ("""            _glass = [[WQPrismGlassView alloc] initWithRadius:compact ? 20 : 24];""",
     """            _glass = [[WQPrismGlassView alloc] initWithRadius:compact ? 24 : 28];"""),
    ("""            _tint.cornerRadius = compact ? 20 : 24;""",
     """            _tint.cornerRadius = compact ? 24 : 28;"""),
    ("""            _icon = [[WQPrismIconTile alloc] initWithSymbol:symbol tone:tone size:compact ? 30 : 36];""",
     """            _icon = [[WQPrismIconTile alloc] initWithSymbol:symbol tone:tone size:compact ? 40 : 50];"""),
    ("""        CGFloat titleSize = compact ? 13 : 15;
        CGFloat metaSize = compact ? 9.5 : 10.5;""",
     """        CGFloat titleSize = compact ? 15 : 17;
        CGFloat metaSize = compact ? 11.5 : 12.5;"""),
    ("""            scaledFontForFont:[UIFont systemFontOfSize:titleSize weight:UIFontWeightSemibold]];""",
     """            scaledFontForFont:[UIFont systemFontOfSize:titleSize weight:UIFontWeightBold]];"""),
    ("""                [self.heightAnchor constraintGreaterThanOrEqualToConstant:(compact ? 104 : 140)],""",
     """                [self.heightAnchor constraintGreaterThanOrEqualToConstant:(compact ? 122 : 162)],"""),

    # Hero: Finder face tile, bigger rounded title, larger radius.
    ("""    WQPrismGlassView *glass = [[WQPrismGlassView alloc] initWithRadius:26];""",
     """    WQPrismGlassView *glass = [[WQPrismGlassView alloc] initWithRadius:30];"""),
    ("""    title.text = WQLocalizedNullable(@"All your containers, in one place.");
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];""",
     """    title.text = WQLocalizedNullable(@"All your containers, in one place.");
    title.font = [UIFont systemFontOfSize:25 weight:UIFontWeightBold];"""),
    ("""    WQPrismIconTile *shield = [[WQPrismIconTile alloc] initWithSymbol:@"checkmark.shield.fill" tone:@"mint" size:58];""",
     """    WQPrismIconTile *shield = [[WQPrismIconTile alloc] initWithSymbol:@"face.smiling.fill" tone:@"sky" size:66];"""),

    # Section headers: small-caps Finder sidebar style.
    ("""    UILabel *label = [UILabel new];
    label.text = title;
    UIFontDescriptor *heading = [[UIFontDescriptor preferredFontDescriptorWithTextStyle:UIFontTextStyleTitle3]
        fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
    label.font = [UIFont fontWithDescriptor:heading size:0];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = UIColor.labelColor;""",
     """    UILabel *label = [UILabel new];
    label.text = title.uppercaseString;
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = UIColor.secondaryLabelColor;"""),

    # Tab bar: Finder icons + opaque blue-selected appearance.
    ("""    return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Home") image:[UIImage systemImageNamed:@"house.fill"] tag:0];""",
     """    return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Home") image:[UIImage systemImageNamed:@"folder.fill"] tag:0];"""),
    ("""        case 1: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Apps") image:[UIImage systemImageNamed:@"square.grid.3x3.fill"] tag:1];""",
     """        case 1: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Apps") image:[UIImage systemImageNamed:@"square.grid.2x2.fill"] tag:1];"""),
    ("""        case 3: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Backups") image:[UIImage systemImageNamed:@"clock.arrow.circlepath"] tag:3];""",
     """        case 3: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Backups") image:[UIImage systemImageNamed:@"archivebox.fill"] tag:3];"""),
    ("""    UITabBarAppearance *bar = [UITabBarAppearance new];
    [bar configureWithDefaultBackground];
    self.tabBar.standardAppearance = bar;
    self.tabBar.scrollEdgeAppearance = bar;""",
     """    UITabBarAppearance *bar = [UITabBarAppearance new];
    [bar configureWithOpaqueBackground];
    bar.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.055 green:0.105 blue:0.200 alpha:1]
            : [UIColor colorWithRed:0.985 green:0.993 blue:1.0 alpha:1];
    }];
    bar.shadowColor = [UIColor colorWithRed:0.04 green:0.50 blue:0.96 alpha:0.18];
    UITabBarItemAppearance *item = bar.stackedLayoutAppearance;
    item.normal.iconColor = UIColor.secondaryLabelColor;
    item.normal.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.secondaryLabelColor,
                                        NSFontAttributeName: [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold]};
    item.selected.iconColor = wq_theme_accent();
    item.selected.titleTextAttributes = @{NSForegroundColorAttributeName: wq_theme_accent(),
                                          NSFontAttributeName: [UIFont systemFontOfSize:10 weight:UIFontWeightBold]};
    self.tabBar.standardAppearance = bar;
    self.tabBar.scrollEdgeAppearance = bar;"""),

    # Navigation bar: Finder material + bold rounded large title.
    ("""    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithDefaultBackground];
    appearance.backgroundColor = [UIColor clearColor];
    appearance.shadowColor = [UIColor clearColor];""",
     """    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithDefaultBackground];
    appearance.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.035 green:0.075 blue:0.150 alpha:0.92]
            : [UIColor colorWithRed:0.965 green:0.982 blue:1.0 alpha:0.92];
    }];
    appearance.shadowColor = [UIColor colorWithRed:0.04 green:0.50 blue:0.96 alpha:0.14];
    appearance.largeTitleTextAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:32 weight:UIFontWeightBold]};
    appearance.titleTextAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold]};"""),

    # Filza direction: no cleanup anywhere in the interface. The Clean tab
    # and tool card become Favorites; the cache-cleaner menu entry is gone.
    ("""        @[@"Cache Cleaner", @"sparkles", @"mint", @"Library/Caches"],""",
     """        @[@"Favorites", @"star.fill", @"sky", @"Favorites"],"""),
    ("""        case 2: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Clean") image:[UIImage systemImageNamed:@"sparkles"] tag:2];""",
     """        case 2: return [[UITabBarItem alloc] initWithTitle:WQLocalizedNullable(@"Favorites") image:[UIImage systemImageNamed:@"star.fill"] tag:2];"""),
    ("""        case 2: return [WQCacheCleanerViewController new];
        case 3: return [WQPrismVaultViewController new];""",
     """        case 2: return [WQFavoritesViewController new];
        case 3: return [WQPrismVaultViewController new];"""),
    ("""    else if (index == 2) [self.navigationController pushViewController:[WQCacheCleanerViewController new] animated:YES];""",
     """    else if (index == 2) [self.navigationController pushViewController:[WQFavoritesViewController new] animated:YES];"""),
    ("""    if ([screen isEqualToString:@"clean"]) return [WQCacheCleanerViewController new];""",
     """    if ([screen isEqualToString:@"clean"]) return [WQFavoritesViewController new];"""),
    ("""        cleanNav.tabBarItem.title = WQLocalizedNullable(@"Clean");""",
     """        cleanNav.tabBarItem.title = WQLocalizedNullable(@"Favorites");"""),
    ("""        NSArray *tools = @[@[@"Apps", @"square.grid.3x3"], @[@"Cache Cleaner", @"trash"], @[@"Go to Path…", @"arrow.right.circle"],""",
     """        NSArray *tools = @[@[@"Apps", @"square.grid.3x3"], @[@"Favorites", @"star"], @[@"Go to Path…", @"arrow.right.circle"],"""),
    ("""    } else if (indexPath.row == 1) {
        if (!_cacheCleaner || _cacheCleaner.parentViewController) _cacheCleaner = [WQCacheCleanerViewController new];
        next = _cacheCleaner;""",
     """    } else if (indexPath.row == 1) {
        next = [WQFavoritesViewController new];"""),
    ("""static void wq_toggle_cache_cleaner_target(UIViewController *host, NSString *path, BOOL isDir)""",
     """static void __attribute__((unused)) wq_toggle_cache_cleaner_target(UIViewController *host, NSString *path, BOOL isDir)"""),
    ("""        // Inside an app's data container: let the Cache Cleaner empty this
        // folder or delete this file on request.
        if (!current.isLink && (current.isDir || current.isRegular) && WQCacheCustomRelativeForPath(current.path, NULL)) {
            NSDictionary *existing = wq_cache_custom_target_for_path(current.path);
            UIAction *cleaner = [UIAction actionWithTitle:WQLocalizedNullable(existing ? @"Remove from Cache Cleaner" : @"Add to Cache Cleaner")
                                                    image:[UIImage systemImageNamed:existing ? @"minus.circle" : @"sparkles"] identifier:nil
                                                  handler:^(UIAction *__unused a) {
                WQItem *latest = currentItem();
                if (latest && weakSelf) wq_toggle_cache_cleaner_target(weakSelf, latest.path, latest.isDir);
            }];
            [actions addObject:cleaner];
        }
""",
     """"""),

    # One-time migration: existing installs switch to the Finder card layout.
    ("""        // Before anything else writes a setting or the crash folder.
        wq_apply_new_install_defaults(""",
     """        // Finder redesign migration: existing installs get the new card
        // layout once; the user can still change it later in Settings.
        if (![NSUserDefaults.standardUserDefaults boolForKey:@"WQFinderUI2026"]) {
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"WQFinderUI2026"];
            [NSUserDefaults.standardUserDefaults setInteger:WQHomeLayoutDefault forKey:@"WQHomeLayout"];
            [NSUserDefaults.standardUserDefaults setBool:NO forKey:kWQFavoritesOnTopPref];
        }
        // Before anything else writes a setting or the crash folder.
        wq_apply_new_install_defaults("""),
])

patch("WQApps.m", [
    ("""    if (wq_deleting_allowed()) {
        [sheet addAction:wq_alert_action(@"Clear Data…", UIAlertActionStyleDestructive, ^(UIAlertAction *__unused a) {
            [self confirmClear:app];
        })];
    }
""",
     """"""),
])

# Settings copy and saved-window titles no longer mention cleaning.
p = root / "main.m"
s = p.read_text()
s = s.replace("no Clear Data in Apps and no cleaning in the Cache Cleaner. ", "")
s = s.replace('[screen isEqualToString:@"clean"] ? @"Cache Cleaner"',
              '[screen isEqualToString:@"clean"] ? @"Favorites"')
p.write_text(s)

# The shortened Settings key must exist in every localization.
for strings in root.glob("*.lproj/Localizable.strings"):
    t = strings.read_text()
    t = t.replace("no Clear Data in Apps and no cleaning in the Cache Cleaner. ", "")
    t = t.replace("không có Xóa Dữ liệu trong các Ứng dụng và không có dọn dẹp trong mục Dọn dẹp Bộ đệm. ", "")
    strings.write_text(t)

print("wqfiles-finder-ui patch applied")
