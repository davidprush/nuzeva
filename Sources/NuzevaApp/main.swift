import NuzevaUI
import Foundation

let words = Array(CommandLine.arguments.dropFirst())
if let v = words.first, CLI.verbs.contains(v) { CLI.run(words) }
else if (CommandLine.arguments[0] as NSString).lastPathComponent == "nuzeva" { CLI.run(["help"]) }
else { NuzevaMain.main() }
