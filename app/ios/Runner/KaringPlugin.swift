#if KARING_APP
import Flutter
import Foundation
import UIKit

final class KaringPlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "app/karing",
            binaryMessenger: registrar.messenger()
        )
        let instance = KaringPlugin(channel: channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        super.init()
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "dataDir":
            do {
                let directory = try documentDirectory()
                result(directory.path)
            } catch {
                result(FlutterError(code: "storage", message: error.localizedDescription, details: nil))
            }
        case "canOpenKaring":
            guard let url = URL(string: "karing://") else {
                result(false)
                return
            }
            result(UIApplication.shared.canOpenURL(url))
        case "openUrl":
            guard let args = call.arguments as? [String: Any],
                  let value = args["url"] as? String,
                  let url = URL(string: value),
                  url.scheme?.lowercased() == "karing" || url.scheme?.lowercased() == "https"
            else {
                result(false)
                return
            }
            UIApplication.shared.open(url, options: [:]) { opened in
                result(opened)
            }
        case "shareText":
            guard let args = call.arguments as? [String: Any],
                  let text = args["text"] as? String,
                  let presenter = UIApplication.shared.keyWindow?.rootViewController
            else {
                result(FlutterError(code: "share", message: "No view controller", details: nil))
                return
            }
            let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(
                    x: presenter.view.bounds.midX,
                    y: presenter.view.bounds.midY,
                    width: 0,
                    height: 0
                )
            }
            presenter.present(activity, animated: true)
            result(nil)
        case "excludeFromBackup":
            guard let args = call.arguments as? [String: Any],
                  let path = args["path"] as? String
            else {
                result(FlutterError(code: "backup", message: "Missing path", details: nil))
                return
            }
            do {
                var url = URL(fileURLWithPath: path)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try url.setResourceValues(values)
                result(nil)
            } catch {
                result(FlutterError(code: "backup", message: error.localizedDescription, details: nil))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func documentDirectory() throws -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        return directory
    }
}
#endif
