import AnnotationCore
import AppKit

FileAvailability.turnOffAutomaticDownloads()

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
