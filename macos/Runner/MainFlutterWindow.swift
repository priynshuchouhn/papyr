import AVFoundation
import Cocoa
import FlutterMacOS
import PDFKit
import Vision

class MainFlutterWindow: NSWindow {
  private var windowChannel: FlutterMethodChannel?
  private var ocrChannel: FlutterMethodChannel?
  private var audioChannel: FlutterMethodChannel?
  private let audio = AudioBridge()
  private var printing: PrintJob?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Content extends under a transparent title bar; the app draws its own
    // top bars and keeps room for the traffic lights.
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = false
    self.minSize = NSSize(width: 820, height: 560)
    self.setFrameAutosaveName("PapyrMainWindow")
    if !self.setFrameUsingName("PapyrMainWindow") {
      self.setContentSize(NSSize(width: 1280, height: 820))
      self.center()
    }

    windowChannel = FlutterMethodChannel(
      name: "papyr/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel?.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "startDrag":
        if let event = NSApp.currentEvent { self.performDrag(with: event) }
        result(nil)
      case "zoom":
        self.zoom(nil)
        result(nil)
      case "printPdf":
        // The system print panel for a PDF, as a sheet on this window.
        guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          let document = PDFDocument(url: URL(fileURLWithPath: path)),
          let operation = document.printOperation(
            for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true)
        else {
          return result(FlutterError(code: "print", message: "The document could not be prepared for printing.", details: nil))
        }
        operation.jobTitle = args["title"] as? String ?? "Papyr"
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        let job = PrintJob { [weak self] printed in
          self?.printing = nil
          result(printed)
        }
        self.printing = job
        operation.runModal(
          for: self, delegate: job,
          didRun: #selector(PrintJob.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
      case "bookmark":
        // A security-scoped bookmark, so a folder the user chose stays
        // reachable after the app restarts (App Sandbox).
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
          return result(nil)
        }
        do {
          let data = try URL(fileURLWithPath: path, isDirectory: true).bookmarkData(
            options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
          result(FlutterStandardTypedData(bytes: data))
        } catch {
          result(FlutterError(code: "bookmark", message: error.localizedDescription, details: nil))
        }
      case "resolveBookmark":
        guard let args = call.arguments as? [String: Any],
          let data = args["data"] as? FlutterStandardTypedData
        else { return result(nil) }
        var stale = false
        do {
          let url = try URL(
            resolvingBookmarkData: data.data, options: [.withSecurityScope], relativeTo: nil,
            bookmarkDataIsStale: &stale)
          // Access lasts for the life of the app.
          let ok = url.startAccessingSecurityScopedResource()
          result(["path": url.path, "stale": stale, "access": ok])
        } catch {
          result(nil)
        }
      case "reduceMotion":
        // Flutter does not pass this accessibility setting on for macOS.
        result(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
      case "pasteboardChangeCount":
        // Lets the app tell whether something else was copied since it
        // last wrote to the clipboard.
        result(NSPasteboard.general.changeCount)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // On-device handwriting recognition for search (Vision framework).
    ocrChannel = FlutterMethodChannel(
      name: "papyr/ocr",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    ocrChannel?.setMethodCallHandler { call, result in
      switch call.method {
      case "recognize":
        guard let args = call.arguments as? [String: Any],
          let png = args["png"] as? FlutterStandardTypedData
        else {
          return result(FlutterError(code: "args", message: "png missing", details: nil))
        }
        DispatchQueue.global(qos: .utility).async {
          let outcome = MainFlutterWindow.recognize(png.data)
          DispatchQueue.main.async { result(outcome) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Recording and playing back audio linked to notes.
    audioChannel = FlutterMethodChannel(
      name: "papyr/audio",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    audioChannel?.setMethodCallHandler { [weak self] call, result in
      self?.audio.handle(call, result: result) ?? result(nil)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  /// Lines of text found in a PNG, top to bottom, each with its box in
  /// image fractions (origin top-left) and Vision's confidence.
  static func recognize(_ data: Data) -> Any {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    if #available(macOS 13.0, *) { request.automaticallyDetectsLanguage = true }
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

/// AAC recording (AVAudioRecorder) and playback (AVAudioPlayer). Files are
/// written where the app says, inside the document's folder.
final class AudioBridge: NSObject, AVAudioPlayerDelegate {
  private var recorder: AVAudioRecorder?
  private var player: AVAudioPlayer?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "permission":
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: result("granted")
      case .notDetermined: result("ask")
      default: result("denied")
      }
    case "start":
      guard let path = args["path"] as? String else { return result(Self.error("path missing")) }
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async {
          guard granted else { return result(FlutterError(code: "denied", message: "Microphone access is off.", details: nil)) }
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
      // Loudness 0–1 for the recording meter.
      guard let r = recorder, r.isRecording else { return result(0.0) }
      r.updateMeters()
      let db = Double(r.averagePower(forChannel: 0))
      result(max(0, min(1, (db + 50) / 50)))
    case "play":
      guard let path = args["path"] as? String else { return result(Self.error("path missing")) }
      let at = args["at"] as? Double ?? 0
      do {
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

/// Reports when a print sheet closes, and whether it printed.
final class PrintJob: NSObject {
  private let done: (Bool) -> Void
  init(done: @escaping (Bool) -> Void) { self.done = done }

  @objc func printOperationDidRun(
    _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
  ) {
    done(success)
  }
}
