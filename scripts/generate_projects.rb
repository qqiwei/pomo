require "xcodeproj"

ROOT = File.expand_path("..", __dir__)
SHARED = %w[PomoModels.swift PomoDatabase.swift PomoViewModel.swift PomoSync.swift PomoViews.swift]

def add_sources(project, target, group, names, prefix = nil)
  names.each do |name|
    path = prefix ? File.join(prefix, name) : name
    ref = group.new_file(path)
    target.source_build_phase.add_file_reference(ref)
  end
end

# ---- macOS app ----
mac_dir = File.join(ROOT, "mac")
mac_project = Xcodeproj::Project.new(File.join(mac_dir, "Pomo.xcodeproj"))
mac_target = mac_project.new_target(:application, "PomoMac", :osx, "14.0")
mac_group = mac_project.main_group.new_group("Pomo", ".")
mac_app_group = mac_group.new_group("PomoMac", "PomoMac")
add_sources(mac_project, mac_target, mac_app_group, ["PomoMacApp.swift"])
kit_group = mac_group.new_group("PomoKit", "PomoKit")
add_sources(mac_project, mac_target, kit_group, SHARED)
font_group = kit_group.new_group("Fonts", "Fonts")
mac_font = font_group.new_file("LXGWWenKai-Medium.ttf")
mac_target.resources_build_phase.add_file_reference(mac_font)
mac_assets = mac_project.main_group.new_file("Pomo/Assets.xcassets")
mac_target.resources_build_phase.add_file_reference(mac_assets)
mac_icon = mac_project.main_group.new_file("Pomo/AppIcon.icns")
mac_target.resources_build_phase.add_file_reference(mac_icon)

mac_target.build_configurations.each do |config|
  s = config.build_settings
  s["PRODUCT_BUNDLE_IDENTIFIER"] = "com.qqiwei.pomo.mac"
  s["PRODUCT_NAME"] = "Pomo"
  s["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
  s["SWIFT_VERSION"] = "5.0"
  s["GENERATE_INFOPLIST_FILE"] = "NO"
  s["INFOPLIST_FILE"] = "PomoMac/Info.plist"
  s["ASSETCATALOG_COMPILER_APPICON_NAME"] = ""
  s["CODE_SIGN_ENTITLEMENTS"] = "PomoMac/PomoMac.entitlements"
  s["CODE_SIGN_STYLE"] = "Automatic"
  s["OTHER_LDFLAGS"] = "$(inherited) -lsqlite3"
  s["ENABLE_HARDENED_RUNTIME"] = "YES"
end
mac_project.save
mac_scheme = Xcodeproj::XCScheme.new
mac_scheme.add_build_target(mac_target)
mac_scheme.set_launch_target(mac_target)
mac_scheme.save_as(mac_project.path, "PomoMac", true)

# ---- iOS app ----
ios_dir = File.join(ROOT, "iphone")
ios_project = Xcodeproj::Project.new(File.join(ios_dir, "Pomo.xcodeproj"))
ios_target = ios_project.new_target(:application, "Pomo", :ios, "17.0")
ios_group = ios_project.main_group.new_group("Pomo", ".")
ios_app_group = ios_group.new_group("Pomo", "Pomo")
add_sources(ios_project, ios_target, ios_app_group, ["PomoIOSApp.swift"])
shared_group = ios_group.new_group("PomoKit", "../mac/PomoKit")
add_sources(ios_project, ios_target, shared_group, SHARED)
ios_font_group = shared_group.new_group("Fonts", "Fonts")
ios_font = ios_font_group.new_file("LXGWWenKai-Medium.ttf")
ios_target.resources_build_phase.add_file_reference(ios_font)
ios_assets = ios_app_group.new_file("Assets.xcassets")
ios_target.resources_build_phase.add_file_reference(ios_assets)

ios_target.build_configurations.each do |config|
  s = config.build_settings
  s["PRODUCT_BUNDLE_IDENTIFIER"] = "com.qqiwei.pomo.ios"
  s["PRODUCT_NAME"] = "Pomo"
  s["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
  s["TARGETED_DEVICE_FAMILY"] = "1,2"
  s["SWIFT_VERSION"] = "5.0"
  s["GENERATE_INFOPLIST_FILE"] = "YES"
  s["INFOPLIST_KEY_CFBundleDisplayName"] = "Pomo"
  s["INFOPLIST_KEY_NSSupportsLiveActivities"] = "YES"
  s["INFOPLIST_KEY_UILaunchScreen_Generation"] = "YES"
  s["INFOPLIST_KEY_UISupportedInterfaceOrientations"] = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
  s["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad"] = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
  s["MARKETING_VERSION"] = "0.3.0"
  s["CURRENT_PROJECT_VERSION"] = "2"
  s["INFOPLIST_KEY_CFBundleShortVersionString"] = "0.3.0"
  s["INFOPLIST_KEY_CFBundleVersion"] = "2"
  s["CODE_SIGN_ENTITLEMENTS"] = "Pomo/PomoIOS.entitlements"
  s["CODE_SIGN_STYLE"] = "Automatic"
  s["OTHER_LDFLAGS"] = "$(inherited) -lsqlite3"
end

# ---- iOS widgets extension (Live Activity) ----
widgets_target = ios_project.new_target(:app_extension, "PomoWidgets", :ios, "17.0")
widgets_group = ios_group.new_group("PomoWidgets", "PomoWidgets")
add_sources(ios_project, widgets_target, widgets_group, ["PomoWidgetsBundle.swift"])
widgets_group.new_file("Info.plist")
models_ref = shared_group.files.find { |f| f.path.end_with?("PomoModels.swift") }
widgets_target.source_build_phase.add_file_reference(models_ref) if models_ref

widgets_target.build_configurations.each do |config|
  s = config.build_settings
  s["PRODUCT_BUNDLE_IDENTIFIER"] = "com.qqiwei.pomo.ios.widgets"
  s["PRODUCT_NAME"] = "PomoWidgets"
  s["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
  s["TARGETED_DEVICE_FAMILY"] = "1,2"
  s["SWIFT_VERSION"] = "5.0"
  s["GENERATE_INFOPLIST_FILE"] = "NO"
  s["INFOPLIST_FILE"] = "PomoWidgets/Info.plist"
  s["MARKETING_VERSION"] = "0.3.0"
  s["CURRENT_PROJECT_VERSION"] = "2"
  s["SKIP_INSTALL"] = "YES"
  s["APPLICATION_EXTENSION_API_ONLY"] = "YES"
  s["CODE_SIGN_STYLE"] = "Automatic"
  s["LD_RUNPATH_SEARCH_PATHS"] = "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"
end

ios_target.add_dependency(widgets_target)
embed_phase = ios_target.new_copy_files_build_phase("Embed Foundation Extensions")
embed_phase.dst_subfolder_spec = "13"
embed_phase.add_file_reference(widgets_target.product_reference, true)

ios_project.save
ios_scheme = Xcodeproj::XCScheme.new
ios_scheme.add_build_target(ios_target)
ios_scheme.set_launch_target(ios_target)
ios_scheme.save_as(ios_project.path, "Pomo", true)

puts "generated projects"
