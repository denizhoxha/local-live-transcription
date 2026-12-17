// Test helper: behaves like "another app using the microphone".
// Opens the default microphone for N seconds (default 20), discards every
// buffer, and exits. Run with:  swift Tests/hold-mic.swift 20
// The terminal you run it from needs Microphone permission.
import AVFoundation

let seconds = CommandLine.arguments.count > 1 ? (Double(CommandLine.arguments[1]) ?? 20) : 20
let engine = AVAudioEngine()
let format = engine.inputNode.inputFormat(forBus: 0)
engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { _, _ in }
do { try engine.start() } catch { print("could not open the microphone: \(error)"); exit(1) }
print("holding the microphone for \(Int(seconds)) s")
Thread.sleep(forTimeInterval: seconds)
engine.stop()
print("released")
