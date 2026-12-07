import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    handleIncomingContexts(connectionOptions.urlContexts)
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    super.scene(scene, openURLContexts: URLContexts)
    handleIncomingContexts(URLContexts)
  }

  private func handleIncomingContexts(_ contexts: Set<UIOpenURLContext>) {
    for context in contexts {
      importIncomingURL(context.url)
    }
  }

  private func importIncomingURL(_ url: URL) {
    let ext = url.pathExtension.lowercased()
    guard ext == "fit" || ext == "gpx" || ext == "slp" else { return }

    let hasAccess = url.startAccessingSecurityScopedResource()
    defer {
      if hasAccess {
        url.stopAccessingSecurityScopedResource()
      }
    }

    let fm = FileManager.default
    guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
      return
    }
    let sessionsDir = docs.appendingPathComponent("slope_sessions", isDirectory: true)
    try? fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

    let rawName = url.lastPathComponent
    let safeName = rawName.isEmpty ? "import.\(ext)" : rawName
    let destURL = sessionsDir.appendingPathComponent(safeName)
    if fm.fileExists(atPath: destURL.path) {
      try? fm.removeItem(at: destURL)
    }
    do {
      try fm.copyItem(at: url, to: destURL)
      let markerURL = sessionsDir.appendingPathComponent(".pending_import")
      try safeName.write(to: markerURL, atomically: true, encoding: .utf8)
    } catch {
      // File copy failed; user can still import manually from Files.
    }
  }
}
