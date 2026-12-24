import CleanerInfrastructure
import Foundation

// Vibe Clean Measure: the helper you give Full Disk Access. It measures the folders it's given and prints their
// sizes. Its sandbox (Resources/Measure.entitlements) lets it read the whole disk and write nowhere, so the permission
// can't be used to change or delete anything. Vibe Clean starts it through launchd (HelperFolderMeasurer).
let folders = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
print(MeasureReport.text(LocalFolderMeasurer().measure(folders)), terminator: "")
