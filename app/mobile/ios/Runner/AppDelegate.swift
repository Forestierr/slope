import AVFoundation
import CoreMotion
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let barometerHandler = SlopeBarometerStreamHandler()
  private let ttsHandler = SlopeTtsHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()

    // 1. iPhone Barometer (CMAltimeter ±0.1 m relative altitude + kPa pressure)
    let baroMethod = FlutterMethodChannel(
      name: "slope/barometer",
      binaryMessenger: messenger
    )
    baroMethod.setMethodCallHandler { call, result in
      switch call.method {
      case "isAvailable":
        result(CMAltimeter.isRelativeAltitudeAvailable())
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let baroEvents = FlutterEventChannel(
      name: "slope/barometer/stream",
      binaryMessenger: messenger
    )
    baroEvents.setStreamHandler(barometerHandler)

    // 2. Concise Telemetry TTS with AVAudioSession music ducking
    let ttsChannel = FlutterMethodChannel(
      name: "slope/tts",
      binaryMessenger: messenger
    )
    ttsChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "speak":
        guard
          let args = call.arguments as? [String: Any],
          let text = args["text"] as? String,
          !text.isEmpty
        else {
          result(false)
          return
        }
        let lang = (args["language"] as? String) ?? "fr-FR"
        let duckMusic = (args["duckMusic"] as? Bool) ?? true
        let rate = (args["rate"] as? Double) ?? 0.54
        self.ttsHandler.speak(
          text: text,
          language: lang,
          duckMusic: duckMusic,
          rate: Float(rate)
        )
        result(true)
      case "stop":
        self.ttsHandler.stop()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class SlopeBarometerStreamHandler: NSObject, FlutterStreamHandler {
  private let altimeter = CMAltimeter()

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      return nil
    }
    altimeter.startRelativeAltitudeUpdates(to: OperationQueue.main) { data, error in
      if let error = error {
        events(
          FlutterError(
            code: "BARO_ERROR",
            message: error.localizedDescription,
            details: nil
          )
        )
        return
      }
      guard let sample = data else { return }
      events([
        "unixS": Date().timeIntervalSince1970,
        "relativeAltM": sample.relativeAltitude.doubleValue,
        "pressureKpa": sample.pressure.doubleValue,
      ])
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    altimeter.stopRelativeAltitudeUpdates()
    return nil
  }
}

private final class SlopeTtsHandler: NSObject, AVSpeechSynthesizerDelegate {
  private let synthesizer = AVSpeechSynthesizer()

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  func speak(text: String, language: String, duckMusic: Bool, rate: Float) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let session = AVAudioSession.sharedInstance()
      let options: AVAudioSession.CategoryOptions =
        duckMusic ? [.duckOthers, .mixWithOthers] : [.mixWithOthers]
      try? session.setCategory(.playback, mode: .voicePrompt, options: options)
      try? session.setActive(true)

      if self.synthesizer.isSpeaking {
        self.synthesizer.stopSpeaking(at: .immediate)
      }

      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = AVSpeechSynthesisVoice(language: language)
      utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
      self.synthesizer.speak(utterance)
    }
  }

  func stop() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if self.synthesizer.isSpeaking {
        self.synthesizer.stopSpeaking(at: .immediate)
      }
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: .notifyOthersOnDeactivation
      )
    }
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer,
    didFinish utterance: AVSpeechUtterance
  ) {
    try? AVAudioSession.sharedInstance().setActive(
      false,
      options: .notifyOthersOnDeactivation
    )
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer,
    didCancel utterance: AVSpeechUtterance
  ) {
    try? AVAudioSession.sharedInstance().setActive(
      false,
      options: .notifyOthersOnDeactivation
    )
  }
}
