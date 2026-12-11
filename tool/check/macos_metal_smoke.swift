import Foundation
import Metal

enum SmokeError: Error {
  case failed(String)
}

func checkMetalCompute() throws {
  let devices = MTLCopyAllDevices()
  print("Metal devices (\(devices.count)): \(devices.map(\.name))")
  guard let device = MTLCreateSystemDefaultDevice() else {
    throw SmokeError.failed("No default Metal device; HDR decode requires Metal compute")
  }
  print("Default Metal device: \(device.name)")
  let library = try device.makeLibrary(source: """
    #include <metal_stdlib>
    using namespace metal;
    kernel void smoke(device uint *output [[buffer(0)]]) {
      output[0] = 42;
    }
    """, options: nil)
  guard let function = library.makeFunction(name: "smoke"),
        let output = device.makeBuffer(length: MemoryLayout<UInt32>.size, options: .storageModeShared),
        let queue = device.makeCommandQueue(),
        let command = queue.makeCommandBuffer(),
        let encoder = command.makeComputeCommandEncoder() else {
    throw SmokeError.failed("Cannot allocate Metal compute resources")
  }
  output.contents().storeBytes(of: UInt32(0), as: UInt32.self)
  let pipeline = try device.makeComputePipelineState(function: function)
  encoder.setComputePipelineState(pipeline)
  encoder.setBuffer(output, offset: 0, index: 0)
  encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1),
                               threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
  encoder.endEncoding()
  command.commit()
  command.waitUntilCompleted()
  guard command.status == .completed else {
    throw SmokeError.failed("Metal command failed: \(String(describing: command.error))")
  }
  let value = output.contents().load(as: UInt32.self)
  guard value == 42 else {
    throw SmokeError.failed("Metal compute returned \(value), expected 42")
  }
  print("Metal compute smoke passed: \(value)")
}

do {
  try checkMetalCompute()
} catch {
  FileHandle.standardError.write(Data("Metal compute smoke failed: \(error)\n".utf8))
  exit(1)
}
