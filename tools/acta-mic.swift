// acta-mic: records an input device as raw PCM (16 kHz, mono, s16le) on stdout.
//
// Replaces `ffmpeg -f avfoundation`, which drops about 10% of the audio frames on
// macOS 27 and so shortens the microphone track against the Teams one.
//
// Usage: acta-mic [--device <part of the device name>]   (default: system input)
// Exit codes: 2 microphone permission denied, 3 device or audio engine error, 64 usage.
import AVFoundation
import CoreAudio
import Foundation

let outputRate = 16000.0

func fail(_ message: String, code: Int32) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(code)
}

func address(
  _ selector: AudioObjectPropertySelector,
  scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(
    mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

/// First device with input streams whose name contains `name`, ignoring case.
func inputDevice(named name: String) -> AudioDeviceID? {
  let system = AudioObjectID(kAudioObjectSystemObject)
  var devicesAddress = address(kAudioHardwarePropertyDevices)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(system, &devicesAddress, 0, nil, &size) == noErr else {
    return nil
  }
  var devices = [AudioDeviceID](
    repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
  guard AudioObjectGetPropertyData(system, &devicesAddress, 0, nil, &size, &devices) == noErr
  else { return nil }

  for device in devices {
    var streamsAddress = address(
      kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
    var streamsSize: UInt32 = 0
    AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, nil, &streamsSize)
    if streamsSize == 0 { continue }  // output-only device

    var nameAddress = address(kAudioObjectPropertyName)
    var deviceName: Unmanaged<CFString>?
    var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard
      AudioObjectGetPropertyData(device, &nameAddress, 0, nil, &nameSize, &deviceName) == noErr,
      let found = deviceName?.takeRetainedValue() as String?
    else { continue }
    if found.localizedCaseInsensitiveContains(name) { return device }
  }
  return nil
}

func requireMicrophonePermission() {
  switch AVCaptureDevice.authorizationStatus(for: .audio) {
  case .authorized:
    return
  case .notDetermined:
    let answered = DispatchSemaphore(value: 0)
    var granted = false
    AVCaptureDevice.requestAccess(for: .audio) {
      granted = $0
      answered.signal()
    }
    answered.wait()
    if granted { return }
    fallthrough
  default:
    fail(
      "Permiso de micrófono denegado: concédeselo a la app que lanza acta en "
        + "Ajustes del Sistema > Privacidad y seguridad > Micrófono.", code: 2)
  }
}

final class Recorder {
  private let engine = AVAudioEngine()
  private let outputFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: outputRate, channels: 1, interleaved: true)!
  private let output = FileHandle.standardOutput
  private var firstBuffer: DispatchTime?
  private var framesWritten: Int64 = 0

  init(deviceName: String?) {
    if let deviceName = deviceName {
      guard var device = inputDevice(named: deviceName) else {
        fail("No hay ningún dispositivo de entrada llamado '\(deviceName)'.", code: 3)
      }
      guard let unit = engine.inputNode.audioUnit,
        AudioUnitSetProperty(
          unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device,
          UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
      else { fail("No se pudo seleccionar el dispositivo '\(deviceName)'.", code: 3) }
    }
    // The engine stops when the device changes (headset unplugged, sample rate change).
    NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in self?.start() }
  }

  func start() {
    let input = engine.inputNode
    input.removeTap(onBus: 0)
    let inputFormat = input.outputFormat(forBus: 0)
    guard inputFormat.sampleRate > 0,
      let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
    else { fail("El dispositivo de entrada no ofrece un formato de audio válido.", code: 3) }

    input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
      self?.write(buffer, using: converter, inputRate: inputFormat.sampleRate)
    }
    do {
      try engine.start()
    } catch {
      fail("No se pudo iniciar la captura del micrófono: \(error.localizedDescription)", code: 3)
    }
  }

  func stop() {
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
  }

  private func write(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter, inputRate: Double) {
    let now = DispatchTime.now()
    let first = firstBuffer ?? now
    firstBuffer = first

    // Keep the track aligned with wall time: after a device change or a stall, the
    // audio that never arrived is written as silence instead of shortening the file.
    let elapsed = Double(now.uptimeNanoseconds - first.uptimeNanoseconds) / 1e9
    let missing = Int64(elapsed * outputRate) - framesWritten
    if missing > Int64(outputRate / 2) {
      try? output.write(contentsOf: Data(count: Int(missing) * 2))
      framesWritten += missing
    }

    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * outputRate / inputRate) + 32
    guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)
    else { return }
    var consumed = false
    var conversionError: NSError?
    converter.convert(to: converted, error: &conversionError) { _, status in
      if consumed {
        status.pointee = .noDataNow
        return nil
      }
      consumed = true
      status.pointee = .haveData
      return buffer
    }
    guard conversionError == nil, converted.frameLength > 0,
      let samples = converted.int16ChannelData
    else { return }
    try? output.write(contentsOf: Data(bytes: samples[0], count: Int(converted.frameLength) * 2))
    framesWritten += Int64(converted.frameLength)
  }
}

var deviceName: String?
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
  let argument = arguments.removeFirst()
  if argument == "--device", !arguments.isEmpty {
    deviceName = arguments.removeFirst()
  } else {
    fail("Uso: acta-mic [--device <parte del nombre del dispositivo>]", code: 64)
  }
}

requireMicrophonePermission()
let recorder = Recorder(deviceName: deviceName)
recorder.start()

signal(SIGPIPE, SIG_IGN)
var signalSources: [DispatchSourceSignal] = []
for number in [SIGINT, SIGTERM] {
  signal(number, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
  source.setEventHandler {
    recorder.stop()
    exit(0)
  }
  source.resume()
  signalSources.append(source)
}
dispatchMain()
