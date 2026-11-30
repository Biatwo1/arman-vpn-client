import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {

    /// The Flutter view is up: the app's channel with it goes up with it
    /// (AppDelegate's side, "app/ios").
    override func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        if let controller = window?.rootViewController as? FlutterViewController {
            (UIApplication.shared.delegate as? AppDelegate)?.setUpChannel(controller)
        }
    }
}
