import Foundation

private enum ProbeError: Error {
    case failed
}

private struct Report: Encodable {
    enum Failure: String, Encodable { case unavailable, invalidResponse }
    let local: OrcaSnapshot.Summary
    let comparison: OrcaSnapshot.Summary?
    var comparisonError: Failure?
}

private func readEnvironment(_ name: String) throws -> OrcaSnapshot.Summary {
    let process = Process()
    let stdout = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["orca", "agent", "list", "--environment", name, "--json"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = try stdout.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw ProbeError.failed }
    return try OrcaSnapshot.decode(data).summary
}

private func run(_ arguments: [String]) throws -> Report {
    switch arguments {
    case []:
        return Report(local: try readEnvironment("local"), comparison: nil)
    case ["--stdin"]:
        let data = try FileHandle.standardInput.readToEnd() ?? Data()
        return Report(local: try OrcaSnapshot.decode(data).summary, comparison: nil)
    case let values where values.count == 2 && values[0] == "--environment":
        let name = values[1]
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.hasPrefix("-") else { throw ProbeError.failed }
        let local = try readEnvironment("local")
        do {
            return Report(local: local, comparison: try readEnvironment(name))
        } catch is OrcaSnapshot.ReadError {
            return Report(local: local, comparison: nil, comparisonError: .invalidResponse)
        } catch {
            return Report(local: local, comparison: nil, comparisonError: .unavailable)
        }
    default:
        throw ProbeError.failed
    }
}

do {
    let report = try run(Array(CommandLine.arguments.dropFirst()))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var data = try encoder.encode(report)
    data.append(0x0A)
    try FileHandle.standardOutput.write(contentsOf: data)
    if report.comparisonError != nil { exit(2) }
} catch {
    FileHandle.standardError.write(Data("Orca check failed.\n".utf8))
    exit(1)
}
