import Foundation
import Testing
@testable import AIIMEDiagnostics

@Test func diagnosticRunnerPreservesFailureStatus() {
  let result = DiagnosticCommandRunner.run(URL(fileURLWithPath: "/bin/sh"),
    arguments: ["-c", "echo controlled-error >&2; exit 7"])
  #expect(result.status == 7)
  #expect(result.output.contains("controlled-error"))
}

@Test func diagnosticRunnerDrainsLargeOutputAndBoundsMemory() {
  let result = DiagnosticCommandRunner.run(URL(fileURLWithPath: "/bin/sh"),
    arguments: ["-c", "i=0; while [ $i -lt 10000 ]; do echo diagnostic-fixture-output; i=$((i+1)); done"],
    outputLimit: 1000)
  #expect(result.status == 0)
  #expect(result.output.contains("已截断"))
  #expect(result.output.utf8.count < 1100)
}

@Test func diagnosticRunnerTimesOutWithoutHanging() {
  let started = Date()
  let result = DiagnosticCommandRunner.run(URL(fileURLWithPath: "/bin/sleep"),
    arguments: ["5"], timeout: 0.1)
  #expect(result.status == -2)
  #expect(result.output.contains("超时"))
  #expect(Date().timeIntervalSince(started) < 2)
}

@Test func diagnosticRunnerStopsAChildIgnoringTermination() async throws {
  let result = DiagnosticCommandRunner.run(URL(fileURLWithPath: "/bin/sh"),
    arguments: ["-c", "trap '' TERM; echo $$; while :; do :; done"], timeout: 0.1)
  #expect(result.status == -2)
  // The fixture has no descendants; only the child created by this test is killed.
  if let pid = result.output.split(separator: "\n").first.flatMap({ Int32($0) }) {
    for _ in 0..<20 {
      if kill(pid, 0) != 0 { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(kill(pid, 0) != 0)
  } else {
    Issue.record("Missing child PID in controlled fixture output")
  }
}
