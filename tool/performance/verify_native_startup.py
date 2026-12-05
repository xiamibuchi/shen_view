#!/usr/bin/env python3
"""Exercise the product's audio bridge against AVFoundation without a Flutter engine."""
import argparse
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
STUBS = r'''
import Foundation
import AVFoundation
typealias FlutterResult = (Any?) -> Void
let FlutterMethodNotImplemented = "not implemented"
final class FlutterError {
  let code: String
  init(code: String, message: String?, details: Any?) { self.code = code }
}
final class FlutterStandardTypedData {
  let data: Data
  init(_ data: Data) { self.data = data }
}
final class FlutterMethodCall {
  let method: String
  let arguments: Any?
  init(_ method: String, _ arguments: Any?) { self.method = method; self.arguments = arguments }
}
final class FlutterViewController {
  final class Engine { let binaryMessenger = 0 }
  let engine = Engine()
}
final class FlutterMethodChannel {
  static var handler: ((FlutterMethodCall, @escaping FlutterResult) -> Void)?
  init(name: String, binaryMessenger: Int) {}
  func setMethodCallHandler(_ handler: @escaping (FlutterMethodCall, @escaping FlutterResult) -> Void) {
    Self.handler = handler
  }
}
enum NativeStartupTrace {
  static var starts: [Double] = []
  static var elapsed: [Double] = []
  static func mark(_ name: String) {
    if name == "native.audio.open.begin" { starts.append(ProcessInfo.processInfo.systemUptime) }
    if name == "native.audio.open.end" { elapsed.append((ProcessInfo.processInfo.systemUptime - starts.last!) * 1000) }
  }
}
'''
CHECKS = r'''
func call(_ method: String, _ arguments: Any? = nil) -> Any? {
  var received = false
  var response: Any?
  FlutterMethodChannel.handler!(FlutterMethodCall(method, arguments)) { value in
    received = true; response = value
  }
  precondition(received, "Missing channel result: \(method)")
  return response
}
fileprivate var audio: NativeMediaAudio? = NativeMediaAudio(controller: FlutterViewController())
func graphIsNil() -> Bool {
  let graph = Mirror(reflecting: audio!).children.first { $0.label == "graph" }!.value
  return Mirror(reflecting: graph).children.isEmpty
}
precondition(graphIsNil(), "Channel registration created an audio graph")
precondition((call("position") as! [String: Any])["queuedBytes"] as! Int == 0)
precondition(call("stop", 123) == nil)
precondition(graphIsNil(), "stop/position created an audio graph")
precondition((call("open", "invalid") as? FlutterError)?.code == "arguments")
precondition(graphIsNil())
for owner in 1...3 {
  if let error = call("open", owner) as? FlutterError {
    precondition(graphIsNil(), "Failed start retained a broken graph")
    fatalError("Audio device unavailable: \(error.code)")
  }
  precondition(!graphIsNil())
  precondition((call("write", ["owner": owner + 1, "bytes": FlutterStandardTypedData(Data(count: 1920))]) as? FlutterError)?.code == "audio_session")
  precondition(call("write", ["owner": owner, "bytes": FlutterStandardTypedData(Data(count: 1920))]) as? Bool == true)
  precondition(call("stop", owner + 1) == nil)
  precondition((call("position") as! [String: Any])["queuedBytes"] as! Int >= 0)
  precondition(call("stop", owner) == nil)
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
  precondition((call("position") as! [String: Any])["queuedBytes"] as! Int == 0)
}
audio = nil
print("Audio registration, first/repeated play, stale owner, stopped callbacks and teardown: passed")
print("openMs: \(NativeStartupTrace.elapsed)")
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    product = (ROOT / 'apps/viewer/macos/Runner/MainFlutterWindow.swift').read_text()
    audio = product.split('private final class NativeMediaAudio {', 1)[1].split('\nclass MainFlutterWindow:', 1)[0]
    source = args.output / 'audio.swift'
    source.write_text(STUBS + '\nprivate final class NativeMediaAudio {' + audio + CHECKS)
    binary = args.output / 'audio-test'
    subprocess.run(['swiftc', '-O', str(source), '-o', str(binary)], check=True)
    subprocess.run([str(binary.resolve())], check=True)


if __name__ == '__main__':
    main()
