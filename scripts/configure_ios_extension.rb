#!/usr/bin/env ruby
# frozen_string_literal: true

require 'pathname'
require 'xcodeproj'

ROOT_DIR = File.expand_path('..', __dir__)
IOS_DIR = File.join(ROOT_DIR, 'platforms', 'flutter', 'ios')
PROJECT_PATH = File.join(IOS_DIR, 'Runner.xcodeproj')

RUNNER_BUNDLE_ID = 'com.youdroid.inputmethod.zhuo'
EXT_BUNDLE_ID = 'com.youdroid.inputmethod.zhuo.keyboard'
EXT_TARGET_NAME = 'ZhuoKeyboardExtension'
XCFRAMEWORK_REL = 'Frameworks/ZhuoFFI.xcframework'

project = Xcodeproj::Project.open(PROJECT_PATH)

runner_target = project.targets.find { |t| t.name == 'Runner' }
raise 'Runner target not found' unless runner_target

tests_target = project.targets.find { |t| t.name == 'RunnerTests' }

# 1. Update project-level deployment target to 15.0
project.build_configurations.each do |cfg|
  cfg.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
end

# 2. Configure Runner & RunnerTests bundle IDs and header/framework search paths
runner_target.build_configurations.each do |cfg|
  cfg.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = RUNNER_BUNDLE_ID
  cfg.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
  cfg.build_settings['SWIFT_VERSION'] = '5.0'
  cfg.build_settings['CODE_SIGNING_ALLOWED[sdk=iphonesimulator*]'] = 'NO'
  cfg.build_settings.delete('HEADER_SEARCH_PATHS')
  cfg.build_settings['HEADER_SEARCH_PATHS[sdk=iphoneos*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64/Headers"
  ]
  cfg.build_settings['HEADER_SEARCH_PATHS[sdk=iphonesimulator*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64_x86_64-simulator/Headers"
  ]
  cfg.build_settings['FRAMEWORK_SEARCH_PATHS'] = [
    '$(inherited)',
    '$(PROJECT_DIR)/Frameworks'
  ]
  cfg.build_settings.delete('LIBRARY_SEARCH_PATHS')
  cfg.build_settings['LIBRARY_SEARCH_PATHS[sdk=iphoneos*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64"
  ]
  cfg.build_settings['LIBRARY_SEARCH_PATHS[sdk=iphonesimulator*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64_x86_64-simulator"
  ]
  cfg.build_settings['OTHER_LDFLAGS'] = [
    '$(inherited)',
    '-lzhuo_ffi',
    '-Wl,-export_dynamic',
    '-dead_strip'
  ]
end

if tests_target
  tests_target.build_configurations.each do |cfg|
    cfg.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = "#{RUNNER_BUNDLE_ID}.RunnerTests"
    cfg.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
  end
end

# 3. Ensure Shared + KeepAlive Swift files are in Runner target
shared_group = project.main_group.find_subpath('Shared', true)
shared_group.set_source_tree('<group>')
shared_group.set_path('Shared')

runner_group = project.main_group.find_subpath('Runner', true)

def ensure_file_ref(group, path_rel)
  basename = File.basename(path_rel)
  existing = group.files.find { |f| File.basename(f.path.to_s) == basename }
  return existing if existing

  group.new_file(path_rel)
end

shared_paths_ref = ensure_file_ref(shared_group, 'ZhuoSharedPaths.swift')
keep_alive_ref = ensure_file_ref(runner_group, 'ZhuoFfiKeepAlive.swift')

[shared_paths_ref, keep_alive_ref].each do |ref|
  already = runner_target.source_build_phase.files_references.any? { |r| r.path == ref.path }
  runner_target.source_build_phase.add_file_reference(ref) unless already
end

# 4. Ensure Frameworks/ZhuoFFI.xcframework reference exists (linked via SDK-conditional LIBRARY_SEARCH_PATHS)
frameworks_group = project.main_group.find_subpath('Frameworks', true)
xcframework_ref = frameworks_group.files.find { |f| f.path.to_s.include?('ZhuoFFI.xcframework') } ||
                  frameworks_group.new_file(XCFRAMEWORK_REL)

runner_target.frameworks_build_phase.remove_file_reference(xcframework_ref)

# 5. Create or update ZhuoKeyboardExtension app-extension target
ext_target = project.targets.find { |t| t.name == EXT_TARGET_NAME }
unless ext_target
  ext_target = project.new_target(:app_extension, EXT_TARGET_NAME, :ios, '15.0')
end

ext_group = project.main_group.find_subpath(EXT_TARGET_NAME, true)
ext_group.set_source_tree('<group>')
ext_group.set_path(EXT_TARGET_NAME)

ext_vc_ref = ensure_file_ref(ext_group, 'KeyboardViewController.swift')
ext_hw_ref = ensure_file_ref(ext_group, 'HandwritingCanvasView.swift')
ext_plist_ref = ensure_file_ref(ext_group, 'Info.plist')
ext_seed_ref = ensure_file_ref(ext_group, 'seed.zdict')
ext_hw_model_ref = ensure_file_ref(ext_group, 'handwriting.zhand')
_ext_bridge_ref = ensure_file_ref(ext_group, 'ZhuoKeyboardExtension-Bridging-Header.h')

[ext_vc_ref, ext_hw_ref, shared_paths_ref].each do |ref|
  already = ext_target.source_build_phase.files_references.any? { |r| r.path == ref.path }
  ext_target.source_build_phase.add_file_reference(ref) unless already
end

[ext_seed_ref, ext_hw_model_ref].each do |res_ref|
  unless ext_target.resources_build_phase.files_references.any? { |r| r.path == res_ref.path }
    ext_target.resources_build_phase.add_file_reference(res_ref)
  end
end

ext_target.frameworks_build_phase.remove_file_reference(xcframework_ref)

ext_target.build_configurations.each do |cfg|
  cfg.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = EXT_BUNDLE_ID
  cfg.build_settings['PRODUCT_NAME'] = '$(TARGET_NAME)'
  cfg.build_settings['INFOPLIST_FILE'] = "#{EXT_TARGET_NAME}/Info.plist"
  cfg.build_settings['SWIFT_OBJC_BRIDGING_HEADER'] = "#{EXT_TARGET_NAME}/ZhuoKeyboardExtension-Bridging-Header.h"
  cfg.build_settings['SWIFT_VERSION'] = '5.0'
  cfg.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
  cfg.build_settings['TARGETED_DEVICE_FAMILY'] = '1,2'
  cfg.build_settings['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  cfg.build_settings['SKIP_INSTALL'] = 'YES'
  cfg.build_settings['CODE_SIGNING_ALLOWED[sdk=iphonesimulator*]'] = 'NO'
  cfg.build_settings.delete('FLUTTER_BUILD_NAME')
  cfg.build_settings.delete('FLUTTER_BUILD_NUMBER')
  cfg.build_settings['MARKETING_VERSION'] = '1.0.0'
  cfg.build_settings['CURRENT_PROJECT_VERSION'] = '1'
  cfg.build_settings.delete('HEADER_SEARCH_PATHS')
  cfg.build_settings['HEADER_SEARCH_PATHS[sdk=iphoneos*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64/Headers"
  ]
  cfg.build_settings['HEADER_SEARCH_PATHS[sdk=iphonesimulator*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64_x86_64-simulator/Headers"
  ]
  cfg.build_settings.delete('LIBRARY_SEARCH_PATHS')
  cfg.build_settings['LIBRARY_SEARCH_PATHS[sdk=iphoneos*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64"
  ]
  cfg.build_settings['LIBRARY_SEARCH_PATHS[sdk=iphonesimulator*]'] = [
    '$(inherited)',
    "$(PROJECT_DIR)/#{XCFRAMEWORK_REL}/ios-arm64_x86_64-simulator"
  ]
  cfg.build_settings['OTHER_LDFLAGS'] = [
    '$(inherited)',
    '-lzhuo_ffi'
  ]
  cfg.build_settings['LD_RUNPATH_SEARCH_PATHS'] = [
    '$(inherited)',
    '@executable_path/Frameworks',
    '@executable_path/../../Frameworks'
  ]
end

# 6. Embed ZhuoKeyboardExtension.appex into Runner
unless runner_target.dependencies.any? { |d| d.target == ext_target }
  runner_target.add_dependency(ext_target)
end

embed_phase = runner_target.copy_files_build_phases.find do |p|
  p.name == 'Embed App Extensions' || p.dst_subfolder_spec == '13'
end
unless embed_phase
  embed_phase = runner_target.new_copy_files_build_phase('Embed App Extensions')
  embed_phase.dst_subfolder_spec = '13' # PlugIns
end

# Move Embed App Extensions before Flutter's "Thin Binary" phase to prevent Xcode 15+ build cycles.
thin_idx = runner_target.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
embed_idx = runner_target.build_phases.index(embed_phase)
if thin_idx && embed_idx && embed_idx > thin_idx
  runner_target.build_phases.delete(embed_phase)
  runner_target.build_phases.insert(thin_idx, embed_phase)
end

appex_ref = ext_target.product_reference
unless embed_phase.files_references.any? { |r| r == appex_ref || r.path == appex_ref.path }
  build_file = embed_phase.add_file_reference(appex_ref)
  build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

project.save
puts "[configure_ios_extension] Configured #{PROJECT_PATH} with #{EXT_TARGET_NAME} (#{EXT_BUNDLE_ID})"
