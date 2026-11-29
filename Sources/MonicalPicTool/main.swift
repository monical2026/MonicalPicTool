import AppKit

if CommandLine.arguments.contains("--screen-status") {
  print(
    CGPreflightScreenCaptureAccess()
      ? "screen-access: available" : "screen-access: requires user authorization")
} else {
  MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = Controller()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
  }

}
