# Shows a macOS notification when a tab finishes or waits, for places where
# the sound is off or cannot be heard
module KnockBoard
  class Banner
    MESSAGES = { 'done' => 'finished', 'waiting' => 'is waiting for you' }

    def show(tab, state)
      message = MESSAGES[state]
      return unless message
      script = "display notification \"Tab #{tab} #{message}\" with title \"Claude Code\""
      Process.detach(spawn('osascript', '-e', script, out: File::NULL, err: File::NULL))
    end
  end
end
