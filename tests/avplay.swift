// Plays a file with AVFoundation (AVAudioPlayer), a different audio stack than afplay.
import AVFoundation
let p = try! AVAudioPlayer(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
p.volume = Float(CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2])! : 0.2)
p.play()
RunLoop.main.run(until: Date().addingTimeInterval(p.duration))
