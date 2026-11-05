import Foundation
import Darwin

// Host OS advisory-lock qualification only. Every process and path belongs to
// this fresh fixture. No Keychain, Rust library, native application or network.
private enum LockCheckError: Error { case failed(String), timeout }
private func require(_ ok: @autoclosure () throws -> Bool, _ label: String) throws {
    guard try ok() else { throw LockCheckError.failed(label) }
}
private func until(_ predicate: () -> Bool, seconds: Double = 5) throws {
    let start=ProcessInfo.processInfo.systemUptime
    while !predicate() {
        guard ProcessInfo.processInfo.systemUptime-start < seconds else { throw LockCheckError.timeout }
        Thread.sleep(forTimeInterval:0.01)
    }
}
private func stopOwned(_ child:Process) {
    guard child.isRunning else { return }
    child.terminate()
    do { try until({!child.isRunning},seconds:1) }
    catch {
        if child.isRunning { _ = Darwin.kill(child.processIdentifier,SIGKILL) }
        try? until({!child.isRunning},seconds:1)
    }
}
private func startChild(_ mode:String,_ directory:URL,_ marker:URL?=nil) throws -> (Process,Pipe) {
    let child=Process();let input=Pipe()
    child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL
    child.arguments=[mode,directory.path]+(marker.map{[$0.path]} ?? [])
    child.standardInput=input
    child.standardOutput=FileHandle.nullDevice
    child.standardError=FileHandle.nullDevice
    try child.run()
    return(child,input)
}
private func contender(_ directory:URL) throws -> Int32 {
    let(child,input)=try startChild("probe",directory);defer{stopOwned(child)}
    try input.fileHandleForWriting.close()
    try until({!child.isRunning})
    return child.terminationStatus
}
private func holder(_ directory:URL) throws -> (Process,Pipe) {
    let marker=directory.appendingPathComponent("holder-ready-"+UUID().uuidString)
    let(child,input)=try startChild("hold",directory,marker)
    do {
        try until({FileManager.default.fileExists(atPath:marker.path) || !child.isRunning})
        try require(child.isRunning && FileManager.default.fileExists(atPath:marker.path),"holder failed to acquire")
        return(child,input)
    } catch {stopOwned(child);throw error}
}
private func expectRejected(_ directory:URL,_ name:String) throws {
    do {
        try NexusVaultFileExclusion(sharedContainer:directory).withExclusive { }
        throw LockCheckError.failed(name)
    } catch is NexusVaultError { }
}

private func runQualification() throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent("nexus-vault-lock-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer{try? FileManager.default.removeItem(at:directory)}
    let file=directory.appendingPathComponent("nexus-rust-auth-v1.lock")
    let(first,input)=try holder(directory);defer{stopOwned(first)}
    try require(try contender(directory)==75,"independent writer must observe busy")
    try input.fileHandleForWriting.write(contentsOf:Data([0x0a]))
    try input.fileHandleForWriting.close()
    try until({!first.isRunning})
    try require(first.terminationStatus==0,"holder clean release")
    try require(try contender(directory)==0,"independent writer succeeds after release")

    let(killed,killedInput)=try holder(directory);defer{stopOwned(killed)}
    try require(try contender(directory)==75,"terminated holder first owns lock")
    killed.terminate()
    try until({!killed.isRunning})
    try? killedInput.fileHandleForWriting.close()
    try require(try contender(directory)==0,"OS releases advisory lock after holder dies")

    try FileManager.default.removeItem(at:file)
    let target=directory.appendingPathComponent("fixture-target")
    let original=Data("nonsecret-lock-fixture".utf8)
    try original.write(to:target)
    try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
    try FileManager.default.createSymbolicLink(at:file,withDestinationURL:target)
    try expectRejected(directory,"symlink lock accepted")
    try require(try Data(contentsOf:target)==original,"symlink target unchanged")
    try FileManager.default.removeItem(at:file)
    try FileManager.default.linkItem(at:target,to:file)
    try expectRejected(directory,"hardlink lock accepted")
    try FileManager.default.removeItem(at:file)
    try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)
    try expectRejected(directory,"directory lock accepted")
    try FileManager.default.removeItem(at:file)
    guard mkfifo(file.path,mode_t(0o600))==0 else {throw LockCheckError.failed("fixture fifo")}
    try expectRejected(directory,"fifo lock accepted")
    try FileManager.default.removeItem(at:file)
    try Data().write(to:file)
    try FileManager.default.setAttributes([.posixPermissions:0o644],ofItemAtPath:file.path)
    try expectRejected(directory,"unsafe lock permissions accepted")
    print("PASS: host Darwin flock across independent processes; busy/release/process-death and symlink/hardlink/directory/FIFO/permissions rejection; fresh temporary fixture only")
}

@main
private enum VaultLockChecks {
    static func main() throws {
        if CommandLine.arguments.count>1 {
            // A watchdog bounds orphaned fixture children if the parent exits.
            DispatchQueue.global().asyncAfter(deadline:.now()+15){Darwin.exit(78)}
            let mode=CommandLine.arguments[1]
            guard CommandLine.arguments.count>=3 else {Darwin.exit(76)}
            let directory=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
            do {
                try NexusVaultFileExclusion(sharedContainer:directory).withExclusive {
                    if mode=="hold" {
                        guard CommandLine.arguments.count==4 else {Darwin.exit(76)}
                        try Data("ready".utf8).write(to:URL(fileURLWithPath:CommandLine.arguments[3]),options:.atomic)
                        _=readLine()
                    } else if mode != "probe" {Darwin.exit(76)}
                }
                Darwin.exit(0)
            } catch NexusVaultError.lockBusy {Darwin.exit(75)}
            catch {Darwin.exit(76)}
        }
        try runQualification()
    }
}
