#!/usr/bin/env ruby
# Sends the lines notify.rb writes to the board over USB serial. If every tab
# opened the serial port, what the board sends would go to whichever of them
# read it, so only this opens it.
# It also tells the board which iTerm tabs Claude Code is running in.
# While the board is not connected the Mac makes the sounds of the board, and
# shows a notification with each.
# Another board that is connected is not taken for it, unless its port is given.
# If the board is not there at the start, this run does not look for it again.
#   ruby daemon.rb [/dev/cu.usbmodemXXXX]
require_relative 'banner'
require_relative 'board_port'
require_relative 'mac_speaker'

module KnockBoard
  class Daemon
    FIFO = '/tmp/knock_board.fifo'
    TAB_COUNT = 8
    SECONDS_BETWEEN_LOOKS = 5
    SECONDS_BETWEEN_FRONT_LOOKS = 1
    # So that pressing again cannot go round and round
    SECONDS_BETWEEN_UNSTICKS = 5
    SKIPPED_START = 'process == "DictationIM" AND eventMessage CONTAINS "Skip start dictation"'
    # One line a session: the position of its tab and its terminal device
    TABS_SCRIPT = <<~APPLESCRIPT
      tell application "iTerm2"
        set out to ""
        repeat with w in windows
          set i to 0
          repeat with t in tabs of w
            set i to i + 1
            repeat with s in sessions of t
              set out to out & i & " " & (tty of s) & linefeed
            end repeat
          end repeat
        end repeat
        return out
      end tell
    APPLESCRIPT
    # The number of the tab in front, or nothing while iTerm is not in front
    FRONT_TAB_SCRIPT = <<~APPLESCRIPT
      tell application "iTerm2"
        if not frontmost then return ""
        tell current window
          set target to unique id of current session of current tab
          set i to 0
          repeat with t in tabs
            set i to i + 1
            repeat with s in sessions of t
              if unique id of s is target then return i as text
            end repeat
          end repeat
        end tell
        return ""
      end tell
    APPLESCRIPT

    def initialize(port)
      @given_port = port
      @here = []
      @reported = []
      @heard = +''
      @states = {}
      @unstuck_at = Time.at(0)
      @looked_at = Time.at(0)
      @front_looked_at = Time.at(0)
      @speaker = MacSpeaker.new
      @banner = Banner.new
    end

    def run
      $stdout.sync = true
      system('mkfifo', FIFO) unless File.pipe?(FIFO)
      # Read-write, so that the pipe stays open when no writer is left
      fifo = File.open(FIFO, File::RDWR)
      watch_dictation
      sound_without_board(fifo) unless connected_port
      loop do
        serial = open_serial(fifo)
        begin
          loop { relay(fifo, serial) }
        rescue Errno::ENXIO, Errno::EIO, IOError
          # The board was unplugged or restarted
          puts 'The board is gone'
          serial.close rescue nil
        end
      end
    end

    private

    # What the board prints. "choose 2" asks for iTerm in front with its
    # second tab selected
    def hear(text)
      print text
      @heard << text
      while (i = @heard.index("\n"))
        line = @heard[0, i].strip
        @heard = @heard[(i + 1)..]
        tab = line[/\Achoose (\d)\z/, 1]
        next unless tab
        script = "tell application \"iTerm2\"\nactivate\ntell tab #{tab} of current window to select\nend tell"
        system('osascript', '-e', script, err: File::NULL, out: File::NULL)
        # A look taken before this may have told the board otherwise, so the
        # next look tells it again
        @front = nil
      end
    end

    # The helper writes "dictation on" and "dictation off" to the pipe
    def watch_dictation
      from_daemon, @to_watcher = IO.pipe
      watcher = spawn('swift', File.join(__dir__, 'dictation.swift'), in: from_daemon, out: FIFO)
      from_daemon.close
      @system_log = IO.popen(['/usr/bin/log', 'stream', '--style', 'compact', '--predicate', SKIPPED_START])
      at_exit do
        Process.kill('TERM', watcher) rescue nil
        Process.kill('TERM', @system_log.pid) rescue nil
      end
    end

    # The log begins with a line that repeats what was asked for, which has
    # the same words in it. A line from the log begins with its date
    def skipped_start?(line)
      line.match?(/\A\d{4}-\d\d-\d\d /) && line.include?('Skip start dictation')
    end

    # After dictation has ended by itself, macOS goes on thinking a request is
    # in progress and skips every start, however often the keys are pressed,
    # until another app comes to the front. Cancelling clears it, and then
    # the board presses the keys once more
    def unstick(serial)
      return if Time.now - @unstuck_at < SECONDS_BETWEEN_UNSTICKS
      @unstuck_at = Time.now
      puts 'The Mac skipped the start of dictation. Cancelling and pressing again'
      @to_watcher.puts('cancel')
      @to_watcher.flush
      sleep 0.5
      serial.syswrite("again\n")
    end

    # The board sounds when a tab becomes done or waiting, and not when it
    # is told so again. Without the board the Mac does the same, and
    # shows a notification
    def remember(line, serial)
      tab, state = line.split
      return unless tab.start_with?('tab')
      if serial.nil? && state != @states[tab]
        number = tab.delete_prefix('tab').to_i
        @banner.show(number, state)
        puts "The Mac sounds for #{line}" if @speaker.announce(number, state)
      end
      @states[tab] = state
    end

    # Tells the board which tab is in front in iTerm, so that its underline
    # follows a tab chosen with the mouse or the keyboard too. A tab that is
    # done or waiting stays bright on the board until it is looked at, and
    # having it in front counts as looking
    def follow_tab_in_front(serial)
      front = IO.popen(['osascript', '-e', FRONT_TAB_SCRIPT], err: File::NULL, &:read).to_i
      return if front.zero?
      lines = []
      lines << "front #{front}\n" unless front == @front
      @front = front
      lines << "tab#{front} idle\n" if %w[done waiting].include?(@states["tab#{front}"])
      lines.each do |line|
        remember(line, serial)
        next unless serial
        # The front line repeats, so print it only when it changes
        puts "-> #{line}" unless line == @printed_front
        @printed_front = line if line.start_with?('front')
        serial.syswrite(line)
        sleep 0.1
      end
    end

    # One round of looking and passing on, a second at the longest. While
    # the board is not connected serial is nil. The looks go on then too:
    # which tabs Claude Code is in gives a background job its tab, and a
    # waiting tab that has been in front sounds when it waits again
    def relay(fifo, serial)
      if SECONDS_BETWEEN_LOOKS <= Time.now - @looked_at
        @looked_at = Time.now
        lines = presence
        send_slowly(serial, lines) if serial
        # The board forgets the tab in front when it restarts
        @front = nil
      end
      if SECONDS_BETWEEN_FRONT_LOOKS <= Time.now - @front_looked_at
        @front_looked_at = Time.now
        follow_tab_in_front(serial)
      end
      readable, = IO.select([fifo, serial, @system_log].compact, nil, nil, 1)
      return unless readable
      skipped = readable.include?(@system_log) && skipped_start?(@system_log.gets.to_s)
      # Pressing again is for the board to do
      unstick(serial) if skipped && serial
      hear(serial.read_nonblock(4096, exception: false).to_s) if serial && readable.include?(serial)
      return unless readable.include?(fifo)
      line = resolve(fifo.gets)
      return unless line
      remember(line, serial)
      return unless serial
      # The dictation line repeats, so print it only when it changes
      puts "-> #{line}" unless line == @dictation
      @dictation = line if line.start_with?('dictation')
      serial.syswrite(line)
    end

    # A line from a background job has no tab. Take the tab Claude Code is
    # in that has never reported under its own number. With two such tabs
    # this cannot tell them apart and takes the first
    def resolve(line)
      sender, state = line.split
      return line if sender == 'dictation'
      if sender == 'job'
        tab = (@here - @reported).first
        return nil unless tab
        return "tab#{tab} #{state}\n"
      end
      @reported << sender.delete_prefix('tab').to_i
      line
    end

    # The board reads a little every frame and drops what does not fit, so
    # several lines at once lose all but the first
    def send_slowly(serial, lines)
      lines.each_line do |line|
        serial.syswrite(line)
        sleep 0.1
      end
    end

    # A line for every tab, here or gone. All of them every time, so that a
    # board that has just restarted catches up
    def presence
      claude_ttys = `ps -axo tty,comm`.lines.map(&:split).select { |_, command| command.to_s.end_with?('claude') }.map(&:first)
      tabs = IO.popen(['osascript', '-e', TABS_SCRIPT], err: File::NULL, &:read).lines.map(&:split)
      @here = tabs.select { |_, tty| claude_ttys.include?(tty.to_s.delete_prefix('/dev/')) }.map { |tab, _| tab.to_i }
      (1..TAB_COUNT).map { |tab| "tab#{tab} #{@here.include?(tab) ? 'here' : 'gone'}\n" }.join
    end

    def connected_port
      return BoardPort.find unless @given_port
      @given_port if File.exist?(@given_port)
    end

    # For the rest of this run
    def sound_without_board(fifo)
      puts 'The board is not connected. The Mac makes the sounds. To use the board, connect it and start the daemon again'
      loop { relay(fifo, nil) }
    end

    # Waits for the board that has gone to come back, as it does when it
    # restarts, the Mac making the sounds meanwhile
    def open_serial(fifo)
      puts 'The board is not connected. The Mac makes the sounds until it is' unless connected_port
      port = nil
      relay(fifo, nil) until (port = connected_port)
      # The board takes a while to start its app after it appears
      appeared_at = Time.now
      relay(fifo, nil) while Time.now - appeared_at < 8
      serial = begin
        File.open(port, File::RDWR | File::NOCTTY | File::NONBLOCK)
      rescue Errno::EBUSY, Errno::ENOENT, Errno::ENXIO
        # Something else has the port, such as a serial console in a browser
        puts "Cannot open #{port}. Trying again"
        return open_serial(fifo)
      end
      # macOS restores the settings on close, so set them after opening
      system('stty', '-f', port, '115200', 'raw', '-echo', 'clocal') || abort('stty failed')
      serial.sync = true
      puts "Sending to #{port}. Ctrl-C to stop"
      # The board has just started, so tell it everything now
      @looked_at = Time.at(0)
      serial
    end
  end
end

KnockBoard::Daemon.new(ARGV[0]).run
