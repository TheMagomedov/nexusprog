import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
      for context in URLContexts {
        if appDelegate.handleDeepLink(context.url) {
          return
        }
      }
    }
    super.scene(scene, openURLContexts: URLContexts)
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
       let url = userActivity.webpageURL,
       let appDelegate = UIApplication.shared.delegate as? AppDelegate,
       appDelegate.handleDeepLink(url) {
      return
    }
    super.scene(scene, continue: userActivity)
  }
}
