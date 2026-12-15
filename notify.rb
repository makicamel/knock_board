#!/usr/bin/env ruby
require 'json'

# Called from Claude Code hooks. Tells the daemon (daemon.rb) the state of
# the iTerm tab this runs in.
#   ruby notify.rb working|waiting|done|idle
module KnockBoard
  class Notifier
    FIFO = '/tmp/knock_board.fifo'

    def initialize(state)
      @state = state
      # iTerm sets this to something like w0t2p0:SESSION-ID
      @session = ENV['ITERM_SESSION_ID'].to_s
    end

    def run
      return unless File.pipe?(FIFO)
      return if idle_reminder?
      # Nonblocking, so that this ends at once when the daemon is not running
      File.open(FIFO, File::WRONLY | File::NONBLOCK) { |fifo| fifo.write("#{sender} #{@state}\n") }
    rescue Errno::ENXIO
    end

    private

    # A background job runs outside iTerm and is only shown in a tab, so it
    # cannot tell which tab it is in. The daemon works that out
    def sender
      @session.include?(':') ? "tab#{tab}" : 'job'
    end

    # Claude Code also sends a Notification when a finished tab has had no
    # input for a while. That is not a tab waiting for a permission
    def idle_reminder?
      return false if @state != 'waiting' || STDIN.tty?
      event = JSON.parse(STDIN.read)
      event['notification_type'] == 'idle_prompt' || event['message'].to_s.include?('waiting for your input')
    rescue JSON::ParserError
      false
    end

    # The number in ITERM_SESSION_ID is from when the tab was made, and goes
    # stale when tabs are closed or moved, so ask iTerm where the tab is now
    def tab
      script = <<~APPLESCRIPT
        tell application "iTerm2"
          repeat with w in windows
            set i to 0
            repeat with t in tabs of w
              set i to i + 1
              repeat with s in sessions of t
                if (unique id of s) is "#{@session.split(':').last}" then return i
              end repeat
            end repeat
          end repeat
        end tell
      APPLESCRIPT
      position = IO.popen(['osascript', '-e', script], err: File::NULL, &:read).to_i
      0 < position ? position : @session[/t(\d+)/, 1].to_i + 1
    end
  end
end

KnockBoard::Notifier.new(ARGV[0]).run
