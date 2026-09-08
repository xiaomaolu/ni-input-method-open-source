import Darwin
import Foundation

/// For bounded diagnostic children only. Drain while running to avoid pipe
/// backpressure; never wait indefinitely or retain unbounded command output.
public enum DiagnosticCommandRunner {
  public struct Result: Sendable {
    public let status: Int32
    public let output: String
  }

  public static func run(_ executable: URL, arguments: [String],
                         timeout: TimeInterval = 20, outputLimit: Int = 64 * 1024) -> Result {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    let descriptor = pipe.fileHandleForReading.fileDescriptor
    guard fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) != -1 else {
      return Result(status: -1, output: "无法准备诊断输出")
    }
    defer { try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close() }
    do { try process.run() } catch {
      return Result(status: -1, output: error.localizedDescription)
    }
    try? pipe.fileHandleForWriting.close()
    var output = Data()
    var truncated = false
    let limit = max(0, outputLimit)
    func drain() {
      var buffer = [UInt8](repeating: 0, count: 4096)
      // Bound each pass so a continuously writing child cannot starve timeout.
      for _ in 0..<32 {
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        if count <= 0 { break }
        let keep = min(count, max(0, limit - output.count))
        output.append(contentsOf: buffer.prefix(keep))
        truncated = truncated || keep < count
      }
    }
    let deadline = ProcessInfo.processInfo.systemUptime + max(0.05, min(timeout, 60))
    while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
      drain()
      Thread.sleep(forTimeInterval: 0.01)
    }
    let timedOut = process.isRunning
    if timedOut {
      process.terminate()
      let grace = ProcessInfo.processInfo.systemUptime + 0.3
      while process.isRunning && ProcessInfo.processInfo.systemUptime < grace {
        drain(); Thread.sleep(forTimeInterval: 0.01)
      }
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    drain()
    let text = String(decoding: output, as: UTF8.self)
      + (truncated ? "\n[诊断输出已截断]" : "")
      + (timedOut ? "\n诊断超时，已停止本次子进程；未确认成功。" : "")
    return Result(status: timedOut ? -2 : process.terminationStatus, output: text)
  }
}
