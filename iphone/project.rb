require 'xcodeproj'
require 'fileutils'

ios = 'app/ios'
id = ENV.fetch('APP_BUNDLE_ID')
group = ENV.fetch('APP_GROUP')
project = Xcodeproj::Project.open("#{ios}/Runner.xcodeproj")
runner = project.targets.find { |target| target.name == 'Runner' }
ext = project.new_target(:app_extension, 'PacketTunnel', :ios, '15.0')
native = project.main_group.new_group('Native', 'Native')
shared = native.new_file('Shared.swift')
runner.add_file_references([shared, native.new_file('Host.swift')])
ext.add_file_references([shared, native.new_file('PacketTunnel.swift')])
runner.add_dependency(ext)
embed = runner.new_copy_files_build_phase('Embed Packet Tunnel')
embed.dst_subfolder_spec = '13'
embed.add_file_reference(ext.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
# Xcode must know that the extension is embedded before Flutter embeds and thins frameworks.
phases = runner.build_phases
phases.move_from(phases.index(embed), phases.index(phases.find { |p| p.display_name == 'Thin Binary' }) || phases.length - 1)

plist = Xcodeproj::Plist
rights = {
  'com.apple.developer.networking.networkextension' => ['packet-tunnel-provider'],
  'com.apple.security.application-groups' => [group]
}
%w[Host Tunnel].each { |name| plist.write_to_path(rights, "#{ios}/Native/#{name}.entitlements") }
info = plist.read_from_path("#{ios}/Runner/Info.plist")
info.merge!('CFBundleDisplayName' => 'Arman VPN', 'ArmanAppGroup' => group,
  'NSLocalNetworkUsageDescription' => '按你的设置允许局域网设备连接本机代理。')
plist.write_to_path(info, "#{ios}/Runner/Info.plist")
plist.write_to_path({
  'CFBundleIdentifier' => '$(PRODUCT_BUNDLE_IDENTIFIER)', 'CFBundleExecutable' => '$(EXECUTABLE_NAME)',
  'CFBundleName' => 'PacketTunnel', 'CFBundleDisplayName' => 'Arman VPN Tunnel',
  'CFBundlePackageType' => 'XPC!', 'CFBundleInfoDictionaryVersion' => '6.0',
  'CFBundleShortVersionString' => ENV.fetch('APP_VERSION'), 'CFBundleVersion' => ENV.fetch('BUILD_NUMBER'),
  'ArmanAppGroup' => group, 'NSExtension' => {
    'NSExtensionPointIdentifier' => 'com.apple.networkextension.packet-tunnel',
    'NSExtensionPrincipalClass' => '$(PRODUCT_MODULE_NAME).PacketTunnel'
  }
}, "#{ios}/Native/Tunnel.plist")
[runner, ext].each do |target|
  host = target == runner
  target.build_configurations.each do |config|
    b = config.build_settings
    b['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0'
    b['SWIFT_VERSION'] = '5.0'
    b['PRODUCT_BUNDLE_IDENTIFIER'] = host ? id : "#{id}.tunnel"
    b['CODE_SIGN_ENTITLEMENTS'] = host ? 'Native/Host.entitlements' : 'Native/Tunnel.entitlements'
    b['HEADER_SEARCH_PATHS'] = ['$(inherited)', '$(SRCROOT)/Native']
    b['OTHER_LDFLAGS'] = ['$(inherited)', '"$(SRCROOT)/Native/libArman.a"',
      '-framework','Security','-framework','CoreFoundation','-framework','SystemConfiguration','-lresolv','-lz']
    next if host
    b['PRODUCT_NAME'] = 'PacketTunnel'
    b['PRODUCT_MODULE_NAME'] = 'PacketTunnel'
    b['OTHER_LDFLAGS'] << '"$(SRCROOT)/Native/libHev.a"'
    b['SWIFT_OBJC_BRIDGING_HEADER'] = 'Native/Extension-Bridge.h'
    b['INFOPLIST_FILE'] = 'Native/Tunnel.plist'
    b['GENERATE_INFOPLIST_FILE'] = 'NO'
    b['SKIP_INSTALL'] = 'YES'
    b['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
    b['TARGETED_DEVICE_FAMILY'] = '1,2'
  end
end
project.save
header = "#{ios}/Runner/Runner-Bridging-Header.h"
File.open(header, 'a') { |f| f.puts "\n#include \"libArman.h\"" }
delegate = "#{ios}/Runner/AppDelegate.swift"
source = File.read(delegate)
needle = 'GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)'
abort 'Unexpected Flutter host template' unless source.include?(needle)
File.write(delegate, source.sub(needle, needle + "\n    IPhoneHost.shared.attach(engineBridge.applicationRegistrar.messenger())"))
