require "xcodeproj"

ROOT = File.expand_path("../..", __dir__)
PROJECT_DIR = File.join(ROOT, "ios")
PROJECT_PATH = File.join(PROJECT_DIR, "Runner.xcodeproj")
BUNDLE_ID = ENV.fetch("BUNDLE_ID", "com.arman.karing")

unless BUNDLE_ID.match?(/\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z/)
  abort "Invalid BUNDLE_ID: #{BUNDLE_ID}"
end

pubspec = File.read(File.join(ROOT, "pubspec.yaml"))
version = pubspec.match(/^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$/m) || abort("Invalid app version")

project = Xcodeproj::Project.open(PROJECT_PATH)
runner = project.targets.find { |target| target.name == "Runner" } || abort("Runner target not found")
runner_group = project.main_group.groups.find { |group| group.display_name == "Runner" }
runner_group ||= project.new_group("Runner", "Runner")

runner.build_configurations.each do |config|
  settings = config.build_settings
  settings["PRODUCT_BUNDLE_IDENTIFIER"] = BUNDLE_ID
  settings["IPHONEOS_DEPLOYMENT_TARGET"] = "15.0"
  settings["SDKROOT"] = "iphoneos"
  settings["TARGETED_DEVICE_FAMILY"] = "1"
  settings["CODE_SIGN_STYLE"] = "Automatic"
  settings["ENABLE_BITCODE"] = "NO"
  settings["MARKETING_VERSION"] = version[1]
  settings["CURRENT_PROJECT_VERSION"] = version[2]
  settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
  settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = ["$(inherited)", "KARING_APP"]
  settings.delete("CODE_SIGN_ENTITLEMENTS")
  settings.delete("DEVELOPMENT_TEAM")
end

plugin = runner_group.new_file("KaringPlugin.swift")
legacy_plugin = runner_group.new_file("IosCorePlugin.swift")
unless runner.source_build_phase.files_references.include?(plugin)
  runner.source_build_phase.add_file_reference(plugin)
end
unless runner.source_build_phase.files_references.include?(legacy_plugin)
  runner.source_build_phase.add_file_reference(legacy_plugin)
end

project.save
