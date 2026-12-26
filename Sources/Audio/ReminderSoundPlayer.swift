import AVFoundation

enum ReminderCue: String {
    case studyEnded = "StudyEnded"
    case restEnded = "RestEnded"
}

protocol ReminderSoundOutput: AnyObject {
    func play(_ cue: ReminderCue, volume: Double)
    func stop()
}

final class ReminderSoundPlayer: NSObject, ReminderSoundOutput, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?

    func play(_ cue: ReminderCue, volume: Double) {
        stop()
        guard volume.isFinite, volume > 0,
              let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
              let nextPlayer = try? AVAudioPlayer(contentsOf: url) else { return }
        nextPlayer.volume = Float(min(1, volume))
        nextPlayer.delegate = self
        player = nextPlayer
        if !nextPlayer.play() { player = nil }
    }

    func stop() {
        player?.stop()
        player = nil
    }

    func audioPlayerDidFinishPlaying(_ finishedPlayer: AVAudioPlayer, successfully flag: Bool) {
        if player === finishedPlayer { player = nil }
    }

    func audioPlayerDecodeErrorDidOccur(_ failedPlayer: AVAudioPlayer, error: Error?) {
        if player === failedPlayer { player = nil }
    }
}
