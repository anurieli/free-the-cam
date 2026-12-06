import Capture
import Foundation

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run(CommandLine.arguments)
} else {
    RecorderApp.main()
}
