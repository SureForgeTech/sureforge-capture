import Darwin
import Foundation
import Security

extension LocalTranscriptionManager {
    nonisolated static let protocolReceipt = "server-protocol-version"
    nonisolated static let currentHelperReceipt = "2\n"

    nonisolated static func requiresUpgrade(_ directory: URL) -> Bool {
        let binary = directory.appendingPathComponent("bugnarrator-transcription")
        guard let handle = try? FileHandle(forReadingFrom: binary) else { return false }
        defer { try? handle.close() }
        let magic = try? handle.read(upToCount: 4)
        guard magic == Data([0xcf, 0xfa, 0xed, 0xfe]) || magic == Data([0xca, 0xfe, 0xba, 0xbe]) else { return false }
        return (try? String(contentsOf: directory.appendingPathComponent(protocolReceipt), encoding: .utf8)) != currentHelperReceipt
    }

    // Only retire this user's signed managed executable. Never kill a process
    // merely because it occupies the transcription port or shares a name.
    nonisolated static func retireVerifiedProcesses(
        _ binary: URL,
        orphanedOnly: Bool = false,
        authenticate: (pid_t) -> Bool = authenticatedServer
    ) throws {
        let expectedPath = binary.resolvingSymlinksInPath().standardizedFileURL.path
        let capacity = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0, count < capacity else { throw Failure("Could not safely enumerate local server processes. Try again.") }
        func ownedProcess(_ pid: pid_t) -> proc_bsdinfo? {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info))) > 0,
                  info.pbi_uid == getuid() else { return nil }
            return info
        }
        func executablePath(_ pid: pid_t) -> String? {
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
            let reportedPath = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return URL(fileURLWithPath: reportedPath).resolvingSymlinksInPath().standardizedFileURL.path
        }
        func isOrphaned(_ info: proc_bsdinfo) -> Bool {
            if info.pbi_ppid == 1 { return true }
            // When Capture exits abruptly, its waiting shell is reparented to
            // launchd. The helper still leads the separate job the shell started.
            let parent = pid_t(info.pbi_ppid)
            return info.pbi_pgid == info.pbi_pid
                && ownedProcess(parent)?.pbi_ppid == 1
                && executablePath(parent).map(LocalServerLaunchCommand.shellImages.contains) == true
        }
        func processStart(_ pid: pid_t, orphanedOnly: Bool) -> UInt64? {
            guard let info = ownedProcess(pid),
                  executablePath(pid) == expectedPath,
                  !orphanedOnly || isOrphaned(info) else { return nil }
            return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
        }
        let recovery = "Quit Capture, stop bugnarrator-transcription in Activity Monitor (Force Quit if needed), then reopen Capture and retry local setup."
        for pid in pids.prefix(Int(count)) where pid != getpid() {
            try Task.checkCancellation()
            guard let started = processStart(pid, orphanedOnly: orphanedOnly) else { continue }
            // Replacing the file while a process still uses it would also
            // prevent later signature checks of the running copy.
            guard authenticate(pid) else {
                if processStart(pid, orphanedOnly: orphanedOnly) != started { continue }
                throw Failure("Could not verify the previous local helper. \(recovery)")
            }
            guard processStart(pid, orphanedOnly: orphanedOnly) == started else { continue }
            if kill(pid, SIGTERM) != 0 && errno != ESRCH { throw Failure("Could not stop the previous local server.") }
            let deadline = Date().addingTimeInterval(5)
            while processStart(pid, orphanedOnly: false) == started, Date() < deadline {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.05)
            }
            if processStart(pid, orphanedOnly: false) == started { throw Failure("The previous local helper did not stop. \(recovery)") }
        }
    }

    nonisolated static func authenticatedServer(_ pid: pid_t) -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              let code else { return false }
        var requirement: SecRequirement?
        let expression = publisherRequirement + " and identifier \"bugnarrator-transcription\""
        guard SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
