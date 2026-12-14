#import "background_shaders.h"
#import "game_settings.h"
#import "shader_store_sharing.h"

#include "../renderer_options.h"

#include <algorithm>
#include <cstdlib>
#include <iterator>
#include <span>
#include <string_view>

#include <rex/chrono.h>
#include <rex/settings_registry.h>

namespace {
struct Choice {
  const char* title;
  const char* value;
};

struct GraphicsOption {
  const char* title;
  const char* setting;
  const char* pairedSetting;
  std::span<const Choice> choices;
  bool restart;
};

// Xbox 360 language ids: 1 = English, 5 = Spanish.
constexpr Choice kLanguage[] = {{"English", "1"}, {"Español", "5"}};
constexpr Choice kResolution[] = {{"1×", "1"}, {"2×", "2"}};
constexpr Choice kAntialiasing[] = {{"Off", "none"}, {"FXAA", "fxaa"}};
constexpr Choice kFrameRate[] = {{"Unlimited", "0"}, {"30 FPS", "30"}, {"60 FPS", "60"}};
constexpr Choice kReadback[] = {{"Off", "none"}, {"Fast", "fast"}, {"Full", "full"}};
constexpr Choice kTextureCompatibility[] = {{"Off", "false"}, {"On", "true"}};
constexpr Choice kTextureFiltering[] = {{"Game", "-1"}, {"Off", "0"}, {"2×", "2"}, {"4×", "3"}};
constexpr Choice kCommandBatching[] = {{"Off", "true"}, {"On", "false"}};
constexpr Choice kDisplayDensity[] = {{"Reduced", "false"}, {"Native", "true"}};
constexpr Choice kGammaTarget[] = {{"sRGB", "false"}, {"16-bit", "true"}};
constexpr GraphicsOption kGraphicsOptions[] = {
    {"Language / Idioma (Next Launch)", "kernel.user_language", nullptr, kLanguage, true},
    {"Frame Rate Limit", "gpu.frame_limit", nullptr, kFrameRate, false},
    {"GPU Readback", "gpu.xenos.readback_resolve", nullptr, kReadback, false},
    {"Texture Fetch Compatibility", "gpu.xenos.allow_invalid_fetch_constants", nullptr,
     kTextureCompatibility, false},
    {"Anisotropic Filtering", "gpu.anisotropic_override", nullptr, kTextureFiltering, false},
    {"GPU Command Batching", "gpu.vulkan.submit_on_primary_buffer_end", nullptr, kCommandBatching, false},
    {"Display Output (Next Launch)", "ui.sdl.high_pixel_density", nullptr, kDisplayDensity, true},
    {"Gamma Target (Next Launch)", "gpu.xenos.gamma_render_target_as_unorm16", nullptr, kGammaTarget, true},
    {"Render Resolution (Next Launch)", "gpu.resolution_scale_x", "gpu.resolution_scale_y",
     kResolution, true},
    {"Antialiasing (Next Launch)", "gpu.xenos.swap_post_effect", nullptr, kAntialiasing, true},
};

NSString* SettingKey(const GraphicsOption& option) {
  return [@"ReXGlue." stringByAppendingString:[NSString stringWithUTF8String:option.setting]];
}

// Graphics presets, values aligned with kGraphicsOptions order:
// language, frame limit, readback, texture fetch, anisotropic, command batching,
// display output, gamma, render resolution, antialiasing.
// nullptr leaves that option untouched.
struct Preset {
  const char* title;
  const char* key;
  const char* values[10];
};
constexpr Preset kPresets[] = {
    {"Potato", "potato", {nullptr, "30", "none", "false", "0", nullptr, "false", "false", "1", "none"}},
    {"Balanced", "balanced", {nullptr, "30", "none", "false", "2", nullptr, "false", "false", "1", "none"}},
    {"High", "high", {nullptr, "60", "none", "false", "3", nullptr, "true", "false", "2", "fxaa"}},
};
NSString* const kPresetKey = @"Graphics.Preset";

void ApplyPreset(const Preset& preset, bool updateRegistry) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  auto& registry = rex::GetSettingsRegistry();
  for (size_t i = 0; i < std::size(kGraphicsOptions); ++i) {
    const char* value = preset.values[i];
    if (!value) {
      continue;
    }
    const GraphicsOption& option = kGraphicsOptions[i];
    [defaults setObject:[NSString stringWithUTF8String:value] forKey:SettingKey(option)];
    if (updateRegistry && !option.restart) {
      registry.SetText(option.setting, value);
    }
  }
  [defaults setObject:[NSString stringWithUTF8String:preset.key] forKey:kPresetKey];
  [defaults setBool:YES forKey:background_shaders::kKey];
}

const Choice* SavedChoice(const GraphicsOption& option) {
  NSString* stored = [NSUserDefaults.standardUserDefaults stringForKey:SettingKey(option)];
  if (!stored) {
    return nullptr;
  }
  const std::string_view value(stored.UTF8String);
  const auto match = std::ranges::find_if(option.choices,
      [value](const Choice& choice) { return choice.value == value; });
  return match == option.choices.end() ? nullptr : &*match;
}
}  // namespace

void AppendGraphicsPreferences(std::vector<std::string>& arguments) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  // Profile display name for the runtime patch (0018-profile-name.patch);
  // read when the guest profile is created, so it applies next launch.
  NSString* profileName = [defaults stringForKey:@"Profile.Name"];
  if (profileName.length) {
    setenv("REX_PROFILE_NAME", profileName.UTF8String, 1);
  }
  if (![defaults stringForKey:kPresetKey]) {
    bool anySaved = false;
    for (const GraphicsOption& option : kGraphicsOptions) {
      anySaved = anySaved || SavedChoice(option) != nullptr;
    }
    if (anySaved) {
      // Existing install with hand-picked settings: leave them alone.
      [defaults setObject:@"custom" forKey:kPresetKey];
    } else {
      // Fresh install (new bundle, LiveContainer variant): start capped at
      // 30 FPS instead of the registry defaults, which run uncapped and hot.
      // Low-memory phones get Potato, everything else Balanced.
      const bool lowMemory = NSProcessInfo.processInfo.physicalMemory <= 5ULL * 1024 * 1024 * 1024;
      ApplyPreset(kPresets[lowMemory ? 0 : 1], false);
    }
  }
  for (const GraphicsOption& option : kGraphicsOptions) {
    if (const Choice* choice = SavedChoice(option)) {
      arguments.emplace_back(std::string("--") + option.setting + "=" + choice->value);
      if (option.pairedSetting) {
        arguments.emplace_back(std::string("--") + option.pairedSetting + "=" + choice->value);
      }
    }
  }
}

namespace {
void AddSettingRow(UIStackView* rows, NSString* title, UIControl* control) {
  UILabel* label = [UILabel new];
  label.text = title;
  label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  label.textColor = UIColor.labelColor;
  label.numberOfLines = 0;
  [control setContentCompressionResistancePriority:UILayoutPriorityRequired
                                            forAxis:UILayoutConstraintAxisHorizontal];
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[label, control]];
  row.spacing = 12;
  row.alignment = UIStackViewAlignmentCenter;
  [row.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
  [rows addArrangedSubview:row];
  control.accessibilityLabel = title;
}

UISegmentedControl* GraphicsControl(const GraphicsOption& option, std::string_view selected,
                                     void (^onManualChange)(void)) {
  NSMutableArray<NSString*>* labels = [NSMutableArray array];
  NSInteger selection = UISegmentedControlNoSegment;
  for (const Choice& choice : option.choices) {
    if (selected == choice.value) {
      selection = labels.count;
    }
    [labels addObject:[NSString stringWithUTF8String:choice.title]];
  }
  UISegmentedControl* segments = [[UISegmentedControl alloc] initWithItems:labels];
  segments.selectedSegmentIndex = selection;
  [segments addAction:[UIAction actionWithHandler:^(UIAction* action) {
    auto* control = (UISegmentedControl*)action.sender;
    const auto index = control.selectedSegmentIndex;
    if (index == UISegmentedControlNoSegment || static_cast<size_t>(index) >= option.choices.size()) {
      return;
    }
    const Choice& choice = option.choices[index];
    auto& registry = rex::GetSettingsRegistry();
    if (option.restart || registry.SetText(option.setting, choice.value)) {
      [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithUTF8String:choice.value]
                                             forKey:SettingKey(option)];
      if (onManualChange) {
        onManualChange();
      }
      return;
    }
    const auto setting = registry.Find(option.setting);
    const std::string active = setting ? (*setting)->GetText() : "";
    const auto match = std::ranges::find_if(option.choices,
        [&active](const Choice& item) { return active == item.value; });
    control.selectedSegmentIndex = match == option.choices.end()
        ? UISegmentedControlNoSegment : std::distance(option.choices.begin(), match);
  }] forControlEvents:UIControlEventValueChanged];
  return segments;
}
}  // namespace

UIView* CreateGameSettingsPanel(BOOL showHUD, void (^setHUDVisible)(BOOL), void (^close)(void)) {
  UIView* backdrop = [UIView new];
  backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
  backdrop.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  backdrop.accessibilityViewIsModal = YES;

  UIView* card = [UIView new];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.backgroundColor = [UIColor colorWithWhite:0.085 alpha:0.98];
  card.layer.cornerRadius = 18;
  [backdrop addSubview:card];

  UILabel* title = [UILabel new];
  title.text = @"Settings";
  title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
  title.accessibilityTraits |= UIAccessibilityTraitHeader;
  UIButton* done = [UIButton systemButtonWithImage:[UIImage systemImageNamed:@"xmark"]
                                  target:nil action:nullptr];
  done.accessibilityLabel = @"Close Settings";
  [done addAction:[UIAction actionWithHandler:^(UIAction*) { close(); }]
      forControlEvents:UIControlEventTouchUpInside];
  UIStackView* header = [[UIStackView alloc] initWithArrangedSubviews:@[title, done]];
  header.translatesAutoresizingMaskIntoConstraints = NO;
  header.alignment = UIStackViewAlignmentCenter;
  [card addSubview:header];

  UIScrollView* scroll = [UIScrollView new];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:scroll];
  UIStackView* rows = [UIStackView new];
  rows.translatesAutoresizingMaskIntoConstraints = NO;
  rows.axis = UILayoutConstraintAxisVertical;
  rows.spacing = 5;
  [scroll addSubview:rows];

  const auto safe = backdrop.safeAreaLayoutGuide;
  NSLayoutConstraint* fitWidth = [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-28];
  NSLayoutConstraint* fitHeight = [card.heightAnchor constraintEqualToAnchor:safe.heightAnchor constant:-28];
  fitWidth.priority = UILayoutPriorityDefaultHigh;
  fitHeight.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
    [card.widthAnchor constraintLessThanOrEqualToConstant:520],
    [card.heightAnchor constraintLessThanOrEqualToConstant:472],
    [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-28],
    [card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-28],
    fitWidth, fitHeight,
    [header.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
    [header.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
    [header.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
    [done.widthAnchor constraintEqualToConstant:44],
    [done.heightAnchor constraintEqualToConstant:44],
    [scroll.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
    [scroll.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
    [scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor],
    [scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
    [rows.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
    [rows.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
    [rows.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
    [rows.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
    [rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
  ]];

  auto& registry = rex::GetSettingsRegistry();

  NSMutableArray* optionControls = [NSMutableArray array];
  for (size_t i = 0; i < std::size(kGraphicsOptions); ++i) {
    [optionControls addObject:NSNull.null];
  }
  __block UISegmentedControl* presetControl = nil;
  __block UISwitch* backgroundToggle = nil;

  NSMutableArray<NSString*>* presetLabels = [NSMutableArray array];
  for (const Preset& preset : kPresets) {
    [presetLabels addObject:[NSString stringWithUTF8String:preset.title]];
  }
  presetControl = [[UISegmentedControl alloc] initWithItems:presetLabels];
  NSString* activePreset = [NSUserDefaults.standardUserDefaults stringForKey:kPresetKey];
  presetControl.selectedSegmentIndex = UISegmentedControlNoSegment;
  for (size_t i = 0; i < std::size(kPresets); ++i) {
    if ([activePreset isEqualToString:[NSString stringWithUTF8String:kPresets[i].key]]) {
      presetControl.selectedSegmentIndex = static_cast<NSInteger>(i);
    }
  }
  [presetControl addAction:[UIAction actionWithHandler:^(UIAction* action) {
    const auto index = ((UISegmentedControl*)action.sender).selectedSegmentIndex;
    if (index < 0 || static_cast<size_t>(index) >= std::size(kPresets)) {
      return;
    }
    const Preset& preset = kPresets[index];
    ApplyPreset(preset, true);
    for (size_t i = 0; i < std::size(kGraphicsOptions); ++i) {
      if (!preset.values[i] || optionControls[i] == NSNull.null) {
        continue;
      }
      UISegmentedControl* control = optionControls[i];
      const GraphicsOption& option = kGraphicsOptions[i];
      for (size_t c = 0; c < option.choices.size(); ++c) {
        if (std::string_view(option.choices[c].value) == std::string_view(preset.values[i])) {
          control.selectedSegmentIndex = static_cast<NSInteger>(c);
        }
      }
    }
    backgroundToggle.on = YES;
  }] forControlEvents:UIControlEventValueChanged];
  AddSettingRow(rows, @"Graphics Preset", presetControl);
  UILabel* presetHelp = [UILabel new];
  presetHelp.text = @"Potato for low-end phones, Balanced recommended, High for strong phones. "
                    @"Resolution, antialiasing and display output apply after reopening the game. "
                    @"Changing any option below switches to a custom setup.";
  presetHelp.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  presetHelp.textColor = UIColor.secondaryLabelColor;
  presetHelp.numberOfLines = 0;
  [rows addArrangedSubview:presetHelp];

  UITextField* profileField = [UITextField new];
  profileField.text = [NSUserDefaults.standardUserDefaults stringForKey:@"Profile.Name"];
  profileField.placeholder = @"User";
  profileField.textAlignment = NSTextAlignmentRight;
  profileField.autocorrectionType = UITextAutocorrectionTypeNo;
  profileField.returnKeyType = UIReturnKeyDone;
  [profileField.widthAnchor constraintEqualToConstant:150].active = YES;
  void (^saveProfileName)(void) = ^{
    NSString* name = [profileField.text
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (name.length > 16) {
      name = [name substringToIndex:16];
      profileField.text = name;
    }
    if (name.length) {
      [NSUserDefaults.standardUserDefaults setObject:name forKey:@"Profile.Name"];
    } else {
      [NSUserDefaults.standardUserDefaults removeObjectForKey:@"Profile.Name"];
    }
  };
  [profileField addAction:[UIAction actionWithHandler:^(UIAction*) { saveProfileName(); }]
         forControlEvents:UIControlEventEditingDidEnd];
  [profileField addAction:[UIAction actionWithHandler:^(UIAction* action) {
    saveProfileName();
    [(UITextField*)action.sender resignFirstResponder];
  }] forControlEvents:UIControlEventPrimaryActionTriggered];
  AddSettingRow(rows, @"Profile Name (Next Launch)", profileField);

  void (^markCustom)(void) = ^{
    [NSUserDefaults.standardUserDefaults setObject:@"custom" forKey:kPresetKey];
    presetControl.selectedSegmentIndex = UISegmentedControlNoSegment;
  };
  for (size_t i = 0; i < std::size(kGraphicsOptions); ++i) {
    const GraphicsOption& option = kGraphicsOptions[i];
    const auto setting = registry.Find(option.setting);
    if (!setting) {
      continue;
    }
    const Choice* saved = option.restart ? SavedChoice(option) : nullptr;
    const std::string selected = saved ? saved->value : (*setting)->GetText();
    UISegmentedControl* control = GraphicsControl(option, selected, markCustom);
    optionControls[i] = control;
    AddSettingRow(rows, [NSString stringWithUTF8String:option.title], control);
  }

  backgroundToggle = background_shaders::Control(l4d1::kBackgroundByDefault);
  AddSettingRow(rows, @"Background shader compilation", backgroundToggle);
  [rows addArrangedSubview:background_shaders::Help()];

  UISwitch* hud = [UISwitch new];
  hud.on = showHUD;
  [hud addAction:[UIAction actionWithHandler:^(UIAction* action) {
    setHUDVisible(((UISwitch*)action.sender).isOn);
  }] forControlEvents:UIControlEventValueChanged];
  AddSettingRow(rows, @"Performance HUD", hud);

  static constexpr double speeds[] = {0.5, 1.0, 2.0};
  UISegmentedControl* speed = [[UISegmentedControl alloc] initWithItems:@[@"½×", @"1×", @"2×"]];
  const auto scaling = registry.Find("clock.no_scaling");
  speed.enabled = scaling && (*scaling)->GetText() == "false";
  const auto current = rex::Clock::GetGuestTimeScalar();
  const auto index = std::ranges::find(speeds, current);
  speed.selectedSegmentIndex = index == std::end(speeds) ? UISegmentedControlNoSegment : index - speeds;
  [speed addAction:[UIAction actionWithHandler:^(UIAction* action) {
    const auto index = ((UISegmentedControl*)action.sender).selectedSegmentIndex;
    if (index >= 0 && static_cast<size_t>(index) < std::size(speeds)) {
      rex::Clock::SetGuestTimeScalar(speeds[index]);
    }
  }] forControlEvents:UIControlEventValueChanged];
  AddSettingRow(rows, @"Game Speed (Cheat)", speed);
  [rows addArrangedSubview:CreateShaderStoreRow()];
  return backdrop;
}
