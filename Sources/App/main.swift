import Capture
import Foundation

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run(CommandLine.arguments)
} else if CommandLine.arguments.contains("--room-check") {
    RoomCheck.run(CommandLine.arguments)
} else {
    RecorderApp.main()
}
