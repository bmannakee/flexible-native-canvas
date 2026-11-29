import Foundation

let code = CLICommands.run(args: Array(CommandLine.arguments.dropFirst()))
exit(code)
