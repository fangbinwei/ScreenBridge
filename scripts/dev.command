#!/usr/bin/env swift
// Double-click in Finder or run ./scripts/dev.command [--dry-arrange].
import AppKit

let project = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let installed = URL(fileURLWithPath: "/Applications/ScreenBridge.app")
let dev = project.appendingPathComponent("dist/ScreenBridge Dev.app")
let releaseID = "local.screenbridge.app"
let devID = releaseID + ".dev"
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ reason: String) -> Never {
    fputs(reason + "\n", stderr)
    exit(1)
}

func running(_ id: String) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
}

func tick() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)) }

func launch(_ url: URL, args: [String] = []) -> NSRunningApplication? {
    let config = NSWorkspace.OpenConfiguration()
    config.arguments = args
    var result: Result<NSRunningApplication, Error>?
    NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
        DispatchQueue.main.async {
            if let app { result = .success(app) }
            else { result = .failure(error ?? CocoaError(.executableNotLoadable)) }
        }
    }
    while result == nil { tick() }
    do { return try result?.get() }
    catch {
        fputs(error.localizedDescription + "\n", stderr)
        return nil
    }
}

guard arguments.isEmpty || arguments == ["--dry-arrange"] else {
    fail("Usage: ./scripts/dev.command [--dry-arrange]")
}
// Finish the build and signing checks before interrupting the release.
let build = Process()
build.executableURL = URL(fileURLWithPath: "/bin/bash")
build.arguments = [project.appendingPathComponent("scripts/build-app.sh").path, "--dev"]
try build.run()
build.waitUntilExit()
guard build.terminationStatus == 0, Bundle(url: dev)?.bundleIdentifier == devID,
      running(devID).isEmpty else { fail("Could not prepare ScreenBridge Dev.") }

var interrupted = false
let signals = [SIGINT, SIGHUP, SIGTERM].map { number -> DispatchSourceSignal in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { interrupted = true }
    source.resume()
    return source
}
let originals = running(releaseID)
if let app = originals.first {
    guard originals.count == 1, app.bundleURL?.path == installed.path,
          Bundle(url: installed)?.bundleIdentifier == releaseID else {
        fail("Quit other copies of ScreenBridge before switching.")
    }
    guard UserDefaults.standard.persistentDomain(forName: releaseID)?["arrangement.journal"] == nil else {
        fail("Wait for ScreenBridge to finish arranging displays before switching.")
    }
    guard app.terminate() else { fail("ScreenBridge could not quit. Dev was not started.") }
    let deadline = Date(timeIntervalSinceNow: 10)
    while !app.isTerminated && Date() < deadline { tick() }
    guard app.isTerminated else { fail("ScreenBridge is still running. Dev was not started.") }
}

var started = false
if !interrupted, running(releaseID).isEmpty, let app = launch(dev, args: arguments) {
    started = true
    print("Quit ScreenBridge Dev to end the test. 退出开发版即可结束测试。")
    while !app.isTerminated {
        tick()
        if interrupted {
            interrupted = false
            _ = app.terminate()
        }
    }
}
// Restore only the copy this session quit, including after launch errors and crashes.
if !originals.isEmpty && running(releaseID).isEmpty {
    guard running(devID).isEmpty, Bundle(url: installed)?.bundleIdentifier == releaseID,
          launch(installed) != nil else { fail("Open ScreenBridge in Applications to resume.") }
}
if !started { exit(1) }
