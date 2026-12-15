import AVFoundation
import Flutter
import UIKit
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bridges: PapyrBridges?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PapyrBridges") {
      bridges = PapyrBridges(messenger: registrar.messenger())
    }
  }
}

/// The app's own platform channels on iPad: the same names and methods as
/// on macOS, so the Dart side is shared.
final class PapyrBridges {
  private let window: FlutterMethodChannel
  private let ocr: FlutterMethodChannel
  private let audioChannel: FlutterMethodChannel
  private let audio = AudioBridge()
  private let pencil: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    window = FlutterMethodChannel(name: "papyr/window", binaryMessenger: messenger)
    ocr = FlutterMethodChannel(name: "papyr/ocr", binaryMessenger: messenger)
    audioChannel = FlutterMethodChannel(name: "papyr/audio", binaryMessenger: messenger)
    pencil = FlutterMethodChannel(name: "papyr/pencil", binaryMessenger: messenger)

    window.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "printPdf":
        guard let path = args["path"] as? String, UIPrintInteractionController.isPrintingAvailable else {
          return result(FlutterError(code: "print", message: "Printing is not available.", details: nil))
        }
        let url = URL(fileURLWithPath: path)
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = args["title"] as? String ?? "Papyr"
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true) { _, completed, _ in result(completed) }
      case "pasteboardChangeCount":
        result(UIPasteboard.general.changeCount)
      case "bookmark":
        // A bookmark keeps a folder picked in Files (iCloud Drive and
        // others) reachable after the app restarts.
        guard let path = args["path"] as? String else { return result(nil) }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
          let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
          result(FlutterStandardTypedData(bytes: data))
        } catch {
          result(FlutterError(code: "bookmark", message: error.localizedDescription, details: nil))
        }
      case "resolveBookmark":
        guard let data = args["data"] as? FlutterStandardTypedData else { return result(nil) }
        var stale = false
        guard
          let url = try? URL(resolvingBookmarkData: data.data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return result(nil) }
        // Access lasts for the life of the app.
        let ok = url.startAccessingSecurityScopedResource()
        result(["path": url.path, "stale": stale, "access": ok])
      case "startDrag", "zoom":
        result(nil)  // window chrome: macOS only
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    ocr.setMethodCallHandler { call, result in
      guard call.method == "recognize" else { return result(FlutterMethodNotImplemented) }
      guard let args = call.arguments as? [String: Any], let png = args["png"] as? FlutterStandardTypedData else {
        return result(FlutterError(code: "args", message: "png missing", details: nil))
      }
      DispatchQueue.global(qos: .utility).async {
        let outcome = PapyrBridges.recognize(png.data)
        DispatchQueue.main.async { result(outcome) }
      }
    }

    audioChannel.setMethodCallHandler { [weak self] call, result in
      self?.audio.handle(call, result: result) ?? result(nil)
    }

    // Apple Pencil double-tap (or squeeze) and the user's preferred action.
    pencil.setMethodCallHandler { call, result in
      switch call.method {
      case "preferredTapAction":
        result(PencilBridge.preferredTapAction())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    PencilBridge.shared.onTap = { [weak self] action in
      self?.pencil.invokeMethod("tap", arguments: action)
    }
    DispatchQueue.main.async { PencilBridge.shared.install() }
  }

  /// Lines of text found in a PNG, top to bottom, each with its box in
  /// image fractions (origin top-left) and Vision's confidence.
  static func recognize(_ data: Data) -> Any {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
    do {
      try VNImageRequestHandler(data: data, options: [:]).perform([request])
    } catch {
      return FlutterError(code: "ocr", message: error.localizedDescription, details: nil)
    }
    return (request.results ?? []).compactMap { observation -> [String: Any]? in
      guard let best = observation.topCandidates(1).first else { return nil }
      let b = observation.boundingBox
      return [
        "text": best.string,
        "confidence": Double(best.confidence),
        "box": [Double(b.minX), Double(1 - b.maxY), Double(b.width), Double(b.height)],
      ]
    }
  }
}

/// Apple Pencil double-tap: a UIPencilInteraction on the app's window.
final class PencilBridge: NSObject, UIPencilInteractionDelegate {
  static let shared = PencilBridge()
  var onTap: ((String) -> Void)?
  private var installed = false

  static func preferredTapAction() -> String {
    switch UIPencilInteraction.preferredTapAction {
    case .ignore: return "ignore"
    case .switchEraser: return "switchEraser"
    case .switchPrevious: return "switchPrevious"
    case .showColorPalette: return "showColorPalette"
    default: return "switchEraser"
    }
  }

  func install() {
    guard !installed else { return }
    let window = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.windows.first }
      .first
    guard let view = window?.rootViewController?.view else {
      // The scene is not up yet; try again shortly.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.install() }
      return
    }
    let interaction = UIPencilInteraction()
    interaction.delegate = self
    view.addInteraction(interaction)
    installed = true
  }

  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    onTap?(PencilBridge.preferredTapAction())
  }
}

/// AAC recording (AVAudioRecorder) and playback (AVAudioPlayer). Files are
/// written where the app says, inside the document's folder.
final class AudioBridge: NSObject, AVAudioPlayerDelegate {
  private var recorder: AVAudioRecorder?
  private var player: AVAudioPlayer?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "permission":
      switch AVAudioSession.sharedInstance().recordPermission {
      case .granted: result("granted")
      case .undetermined: result("ask")
      default: result("denied")
      }
    case "start":
      guard let path = args["path"] as? String else { return result(Self.error("path missing")) }
      AVAudioSession.sharedInstance().requestRecordPermission { granted in
        DispatchQueue.main.async {
          guard granted else {
            return result(FlutterError(code: "denied", message: "Microphone access is off.", details: nil))
          }
          result(self.startRecording(path))
        }
      }
    case "pause":
      recorder?.pause()
      result(recorder?.currentTime ?? 0)
    case "resume":
      result(recorder?.record() ?? false)
    case "stop":
      let time = recorder?.currentTime ?? 0
      recorder?.stop()
      recorder = nil
      result(time)
    case "level":
      guard let r = recorder, r.isRecording else { return result(0.0) }
      r.updateMeters()
      let db = Double(r.averagePower(forChannel: 0))
      result(max(0, min(1, (db + 50) / 50)))
    case "play":
      guard let path = args["path"] as? String else { return result(Self.error("path missing")) }
      let at = args["at"] as? Double ?? 0
      do {
        try Self.activate(record: false)
        if player?.url?.path != path {
          player?.stop()
          player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
          player?.delegate = self
          player?.prepareToPlay()
        }
        player?.currentTime = max(0, min(at, player?.duration ?? 0))
        result(player?.play() ?? false)
      } catch {
        result(Self.error(error.localizedDescription))
      }
    case "pausePlayback":
      player?.pause()
      result(nil)
    case "stopPlayback":
      player?.stop()
      player = nil
      result(nil)
    case "seek":
      if let p = player { p.currentTime = max(0, min(args["at"] as? Double ?? 0, p.duration)) }
      result(nil)
    case "playback":
      guard let p = player else { return result(nil) }
      result(["position": p.currentTime, "duration": p.duration, "playing": p.isPlaying])
    case "duration":
      guard let path = args["path"] as? String,
        let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
      else { return result(nil) }
      result(p.duration)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func activate(record: Bool) throws {
    let session = AVAudioSession.sharedInstance()
    if record {
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
    } else if session.category != .playAndRecord {
      try session.setCategory(.playback, mode: .spokenAudio)
    }
    try session.setActive(true)
  }

  private func startRecording(_ path: String) -> Any {
    recorder?.stop()
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 44100,
      AVNumberOfChannelsKey: 1,
      AVEncoderBitRateKey: 64000,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]
    do {
      try Self.activate(record: true)
      let r = try AVAudioRecorder(url: url, settings: settings)
      r.isMeteringEnabled = true
      guard r.record() else { return Self.error("Recording could not start.") }
      recorder = r
      return true
    } catch {
      return Self.error(error.localizedDescription)
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {}

  private static func error(_ message: String) -> FlutterError {
    FlutterError(code: "audio", message: message, details: nil)
  }
}
