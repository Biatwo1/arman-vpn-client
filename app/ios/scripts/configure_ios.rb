require "xcodeproj"

ROOT = File.expand_path("../..", __dir__)
PROJECT_DIR = File.join(ROOT, "ios")
PROJECT_PATH = File.join(PROJECT_DIR, "Runner.xcodeproj")
BUNDLE_ID = ENV.fetch("BUNDLE_ID", "com.arman.firefoxvpn")
TEAM_ID = ENV.fetch("APPLE_TEAM_ID", "")

unless BUNDLE_ID.match?(/\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z/)
  abort "Invalid BUNDLE_ID: #{BUNDLE_ID}"
end

APP_GROUP = ENV["APP_GROUP"].to_s.empty? ? "group.#{BUNDLE_ID}" : ENV["APP_GROUP"]
TUNNEL_ID = ENV["TUNNEL_BUNDLE_ID"].to_s.empty? ? "#{BUNDLE_ID}.tunnel" : ENV["TUNNEL_BUNDLE_ID"]
PUBSPEC = File.read(File.join(ROOT, "pubspec.yaml"))
VERSION = PUBSPEC.match(/^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$/m) || abort("Invalid app version")
MARKETING_VERSION = VERSION[1]
BUILD_NUMBER = VERSION[2]

def replace_placeholders(path, values)
  content = File.read(path)
  values.each { |key, value| content.gsub!(key, value) }
  File.write(path, content)
end

replace_placeholders(
  File.join(PROJECT_DIR, "Runner", "Info.plist"),
  "__APP_GROUP__" => APP_GROUP,
  "__TUNNEL_BUNDLE_ID__" => TUNNEL_ID,
)
replace_placeholders(
  File.join(PROJECT_DIR, "ArmanTunnel", "Info.plist"),
  "__APP_GROUP__" => APP_GROUP,
  "__TUNNEL_BUNDLE_ID__" => TUNNEL_ID,
)
replace_placeholders(
  File.join(PROJECT_DIR, "Runner", "Runner.entitlements"),
  "__APP_GROUP__" => APP_GROUP,
)
replace_placeholders(
  File.join(PROJECT_DIR, "ArmanTunnel", "ArmanTunnel.entitlements"),
  "__APP_GROUP__" => APP_GROUP,
)

project = Xcodeproj::Project.open(PROJECT_PATH)
runner = project.targets.find { |target| target.name == "Runner" } || abort("Runner target not found")

def group(project, parent, name)
  parent.groups.find { |item| item.display_name == name } || project.new_group(name, name)
end

def add_source(target, reference)
  target.source_build_phase.add_file_reference(reference) unless target.source_build_phase.files_references.include?(reference)
end

def copy_phase(target, name, destination)
  phase = target.new_copy_files_build_phase(name)
  phase.dst_subfolder_spec = destination
  phase
end

def configure(target, bundle_id, deployment_target, team_id)
  target.build_configurations.each do |config|
    settings = config.build_settings
    settings["PRODUCT_BUNDLE_IDENTIFIER"] = bundle_id
    settings["IPHONEOS_DEPLOYMENT_TARGET"] = deployment_target
    settings["SDKROOT"] = "iphoneos"
    settings["TARGETED_DEVICE_FAMILY"] = "1"
    settings["CODE_SIGN_STYLE"] = "Automatic"
    settings["DEVELOPMENT_TEAM"] = team_id unless team_id.empty?
    settings["ENABLE_BITCODE"] = "NO"
    settings["CLANG_ENABLE_MODULES"] = "YES"
    settings["SWIFT_VERSION"] = "5.0"
  end
end

configure(runner, BUNDLE_ID, "15.0", TEAM_ID)
runner.build_configurations.each do |config|
  config.build_settings["CODE_SIGN_ENTITLEMENTS"] = "Runner/Runner.entitlements"
  config.build_settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
end

runner_group = group(project, project.main_group, "Runner")
shared_group = group(project, project.main_group, "Shared")
tunnel_group = group(project, project.main_group, "ArmanTunnel")

plugin = runner_group.new_file("IosCorePlugin.swift")
shared = shared_group.new_file("ArmanConfig.swift")
add_source(runner, plugin)
add_source(runner, shared)

mobile = project.frameworks_group.new_file("Frameworks/Mobile.xcframework")
runner.frameworks_build_phase.add_file_reference(mobile)
runner_embed = copy_phase(runner, "Embed Arman Frameworks", "10")
runner_embed.add_file_reference(mobile, "CodeSignOnCopy")

extension = project.new_target(:app_extension, "ArmanTunnel", :ios, "15.0")
configure(extension, TUNNEL_ID, "15.0", TEAM_ID)
extension.build_configurations.each do |config|
  settings = config.build_settings
  settings["PRODUCT_NAME"] = "ArmanTunnel"
  settings["MARKETING_VERSION"] = MARKETING_VERSION
  settings["CURRENT_PROJECT_VERSION"] = BUILD_NUMBER
  settings["INFOPLIST_FILE"] = "ArmanTunnel/Info.plist"
  settings["CODE_SIGN_ENTITLEMENTS"] = "ArmanTunnel/ArmanTunnel.entitlements"
  settings["APPLICATION_EXTENSION_API_ONLY"] = "YES"
  settings["SWIFT_OBJC_BRIDGING_HEADER"] = "ArmanTunnel/Hev-Bridging-Header.h"
  settings["HEADER_SEARCH_PATHS"] = [
    "$(inherited)",
    "$(SRCROOT)/../android/hev-socks5-tunnel/include",
  ]
  settings["LD_RUNPATH_SEARCH_PATHS"] = [
    "$(inherited)",
    "@executable_path/Frameworks",
    "@executable_path/../../Frameworks",
  ]
end

[
  "PacketTunnelProvider.swift",
  "HevBridge.m",
  "HevBridge.h",
  "Hev-Bridging-Header.h",
].each do |name|
  add_source(extension, tunnel_group.new_file(name))
end
add_source(extension, shared)

hev = project.frameworks_group.new_file("Frameworks/libhev-socks5-tunnel.xcframework")
extension.frameworks_build_phase.add_file_reference(hev)
extension.frameworks_build_phase.add_file_reference(mobile)
extension_embed = copy_phase(extension, "Embed Arman Frameworks", "10")
extension_embed.add_file_reference(mobile, "CodeSignOnCopy")

dependency = project.new(Xcodeproj::Project::Object::PBXTargetDependency)
dependency.name = "ArmanTunnel"
dependency.target = extension
proxy = project.new(Xcodeproj::Project::Object::PBXContainerItemProxy)
proxy.containerPortalReference = project.root_object
proxy.proxyType = "1"
proxy.remoteGlobalIDString = extension.uuid
proxy.remoteInfo = "ArmanTunnel"
dependency.targetProxy = proxy
runner.dependencies << dependency

extension_embed_app = copy_phase(runner, "Embed App Extensions", "13")
extension_embed_app.add_file_reference(extension.product_reference, "CodeSignOnCopy")

project.save
