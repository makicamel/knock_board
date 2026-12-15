# Knock Board: an Adventure Board that is the way in to Claude Code.
#
#   A      start or stop dictation (right Command twice)
#   B      Enter, ending dictation first when it is on
#   D-pad  choose a tab, up to 8
#
# Choosing a tab prints a line such as "choose 2", and the daemon on the Mac
# brings iTerm to the front and selects that tab. Sending Command and a digit
# as keys would go to whichever app is in front.
#
# The Mac sends lines such as "tab2 done" over the serial port. A state is
# working, waiting (for the person, in the middle of a task), done or idle.
# "tab2 here" and "tab2 gone" say whether Claude Code is in the tab at all.
# The LEDs show the digits of the tabs it is in, four to a row. A done tab
# is bright, a waiting tab blinks and the rest are dim.
#
# Compiling this on the board runs out of memory, so compile it on the Mac
# and put it in /home as app.mrb:
#   mrbc -o app.mrb app.rb
require 'adventure_board'
GC.start
# The board libraries are compiled on the board when first used. Load them
# here, one at a time, while the free memory is still in one piece. Loading
# them from inside App#initialize hangs when this runs as the boot app
AdventureBoard.matrix
GC.start
AdventureBoard.buttons
GC.start
AdventureBoard.speaker
GC.start
require 'usb/hid'

module KnockBoard
  # iTerm's Command 9 means the last tab, so digits reach 8 tabs
  TAB_COUNT = 8

  module Keyboard
    # Modifiers are bits in the HID report, not keycodes
    RIGHT_COMMAND = 0x80

    # As long as a finger would hold it, measured on the Mac keyboard.
    # macOS did not take two presses of 20 ms each as pressing a key twice,
    # and took two of 100 ms only some of the time
    def self.tap(modifier, keycode)
      USB::HID.keyboard_send(modifier, keycode)
      sleep_ms 160
      USB::HID.keyboard_release
      sleep_ms 150
    end

    def self.toggle_dictation
      tap(RIGHT_COMMAND, 0)
      tap(RIGHT_COMMAND, 0)
    end

    def self.enter
      tap(0, USB::HID::Keycode::KC_ENTER)
    end

  end

  class Tabs
    def initialize
      @states = []
      TAB_COUNT.times { @states << 'none' }
    end

    # Returns the new state when it changed
    def update(line)
      words = line.strip.split(' ')
      tab = words[0].to_s[3..].to_i - 1
      state = words[1].to_s
      return nil if tab < 0 || TAB_COUNT <= tab || @states[tab] == state
      # here and gone come every few seconds and must not undo a state
      return nil if state == 'here' && present?(tab)
      @states[tab] = { 'here' => 'idle', 'gone' => 'none' }[state] || state
      [tab, state]
    end

    def state(tab)
      @states[tab]
    end

    def present?(tab)
      @states[tab] != 'none'
    end

    def seen(tab)
      @states[tab] = 'idle' if @states[tab] == 'done' || @states[tab] == 'waiting'
    end
  end

  class Display
    # 3 by 5 dots a digit, three bits a row, top row first
    DIGITS = [
      0b010_110_010_010_111, 0b111_001_111_100_111, 0b111_001_111_001_111, 0b101_101_111_001_001,
      0b111_100_111_001_111, 0b111_100_111_101_111, 0b111_001_001_001_001, 0b111_101_111_101_111
    ]
    COLUMNS = 4
    IDLE = 0x80
    BRIGHT = 0xFF
    # A working tab glows between these, like the lock of Open Treasure:
    # it stays at the low end for a while, rises and comes back
    GLOW_LOW = 0x80
    BAR_ROWS = 16
    BAR_LENGTH = (BAR_ROWS - 1) * 16
    # How far past each end the spot goes, so that it fades in and out
    BAR_MARGIN = 32
    # Frames for the spot to climb once
    BAR_FRAMES = 45
    GLOW_HIGH = 0xE0
    GLOW_FRAMES = 93
    GLOW_LOW_FRAMES = 37

    def initialize(matrix)
      @matrix = matrix
      @matrix.brightness = 2
    end

    def draw(tabs, frame, chosen:, dictating:)
      @matrix.clear_drawing
      blink = (frame / 5) % 2 == 0
      TAB_COUNT.times do |tab|
        next unless tabs.present?(tab)
        case tabs.state(tab)
        when 'working'
          digit(tab, glow(frame))
        when 'done'
          digit(tab, BRIGHT)
        when 'waiting'
          digit(tab, BRIGHT) if blink
        else
          digit(tab, IDLE)
        end
      end
      @matrix.draw_rect(left(chosen), top(chosen) + 5, 3, 1, 0xA0)
      draw_dictation_bar(frame) if dictating
      @matrix.blit
      @matrix.show
    end

    # While dictation is on the bar at the right edge is lit from top to
    # bottom, and a bright spot with soft edges climbs it again and again:
    # slowly at first, fast through the middle, slowly again at the top.
    # Positions are in sixteenths of a row
    def draw_dictation_bar(frame)
      part = (frame % BAR_FRAMES) * 255 / BAR_FRAMES
      # 0..255 along an S curve
      along = part * part * (765 - 2 * part) / 65025
      spot = BAR_LENGTH + BAR_MARGIN - along * (BAR_LENGTH + BAR_MARGIN * 2) / 255
      BAR_ROWS.times do |row|
        distance = row * 16 - spot
        distance = -distance if distance < 0
        level = BRIGHT - distance * 4
        @matrix.set_pixel(15, row, level < IDLE ? IDLE : level)
      end
    end

    # Three dots in the middle, the glow passing slowly from left to right:
    # nothing has come from the Mac yet
    def draw_loading(frame)
      @matrix.clear_drawing
      3.times do |dot|
        @matrix.draw_rect(3 + dot * 4, 7, 2, 2, glow(frame - dot * 14))
      end
      @matrix.blit
      @matrix.show
    end

    def clear
      @matrix.clear
      @matrix.show
    end

    private

    def glow(frame)
      phase = frame % GLOW_FRAMES
      return GLOW_LOW if phase < GLOW_LOW_FRAMES
      half = (GLOW_FRAMES - GLOW_LOW_FRAMES) / 2
      phase -= GLOW_LOW_FRAMES
      rise = phase < half ? phase : half * 2 - phase
      GLOW_LOW + (GLOW_HIGH - GLOW_LOW) * rise / half
    end

    def left(tab)
      (tab % COLUMNS) * 4
    end

    def top(tab)
      1 + (tab / COLUMNS) * 8
    end

    def digit(tab, level)
      shape = DIGITS[tab]
      15.times do |i|
        @matrix.set_pixel(left(tab) + i % 3, top(tab) + i / 3, level) if (shape >> (14 - i)) & 1 == 1
      end
    end
  end

  class App
    # Each tab finishes on its own pitch
    # Two notes back and forth; each tab starts a step higher
    TUNES = ['egeg', 'fafa', 'gbgb', 'a>c<a>c', 'b>d<b>d', '>cece', '>dfdf', '>egeg']
    # The digits are in two rows of four, so up and down move by four
    FRAMES_TO_TRUST_A_PRESS = 120
    FRAMES_BETWEEN_PRESSES = 15
    # A report of the tab in front that left the Mac before the press arrives
    # after it, and would take the underline back
    FRAMES_TO_TRUST_A_CHOICE = 40
    STEPS = { left: TAB_COUNT - 1, right: 1, up: TAB_COUNT - 4, down: 4 }

    def initialize
      @display = Display.new(AdventureBoard.matrix)
      @buttons = AdventureBoard.buttons
      @speaker = AdventureBoard.speaker
      @tabs = Tabs.new
      @chosen = 0
      @dictating = false
      @frame = 0
      @input = ''
      @running = true
      @sounding = false
      @sound_started_at = 0
      @loaded = false
      @toggled_at = -FRAMES_TO_TRUST_A_PRESS
      @pressed_at = -FRAMES_BETWEEN_PRESSES
      @chose_at = -FRAMES_TO_TRUST_A_CHOICE
    end

    def run
      STDIN.raw!
      @speaker.reset
      puts 'ready'
      while @running
        read_serial
        rest_speaker
        handle_buttons
        if @loaded
          @display.draw(@tabs, @frame, chosen: @chosen, dictating: @dictating)
        else
          @display.draw_loading(@frame)
        end
        @frame += 1
        sleep_ms 30
      end
    ensure
      @speaker.stop
      @display.clear
    end

    private

    # The dictation bar turns at once on a press, and the Mac, which knows
    # when dictation ends by itself, puts it right. What the Mac says lags
    # by a few seconds, so it is not heard just after a press
    def hear(line)
      if line.start_with?('dictation ')
        @dictating = line.end_with?('on') if FRAMES_TO_TRUST_A_PRESS <= @frame - @toggled_at
        return
      end
      # The Mac skipped the start of dictation and has been put right
      if line == 'again'
        Keyboard.toggle_dictation
        @toggled_at = @frame
        return
      end
      # The tab in front in iTerm, however it was brought there
      if line.start_with?('front ')
        return if @frame - @chose_at < FRAMES_TO_TRUST_A_CHOICE
        tab = line[6..].to_i - 1
        @chosen = tab if 0 <= tab && tab < TAB_COUNT
        return
      end
      changed = @tabs.update(line)
      announce(changed[0], changed[1]) if changed
    end

    def read_serial
      chunk = STDIN.read_nonblock(32)
      return if chunk.nil? || chunk.empty?
      # Ctrl-C does not interrupt in raw mode
      @running = false if chunk.include?("\x03")
      @input << chunk
      while (i = @input.index("\n"))
        @loaded = true
        hear(@input[0, i].strip)
        @input = @input[(i + 1)..] || ''
      end
    end

    def announce(tab, state)
      mml = TUNES[tab] if state == 'done'
      mml = '<<a8a8a8' if state == 'waiting'
      return unless mml
      # A triangle wave (@1) at half volume, so that it does not startle.
      # The rest gives the amplifier time to come on before the first note
      @speaker.play_mml('@1 v8 t160 o6 l16 r8 ' + mml)
      @sounding = true
      @sound_started_at = @frame
    end

    # The amplifier stays on after a sound and hisses, so turn it off as
    # soon as the sound is over
    def rest_speaker
      # playing? is false until the player has had a turn, so give it time
      return if !@sounding || @frame - @sound_started_at < 60 || @speaker.playing?
      @speaker.stop
      @sounding = false
    end

    def toggle_dictation
      Keyboard.toggle_dictation
      @dictating = !@dictating
      @toggled_at = @frame
    end

    # macOS keeps dictation on after Enter, so end it first. The wait lets
    # the last words be put in before they are sent
    def send_words
      if @dictating
        toggle_dictation
        sleep_ms 500
      end
      Keyboard.enter
    end

    def handle_buttons
      @buttons.each_press do |name|
        if name == :a || name == :b
          # Sending the keys takes over half a second, and a second press
          # comes in from that time: the bounce of letting go, or a finger
          # that did not see anything happen. It would undo the first
          next if @frame - @pressed_at < FRAMES_BETWEEN_PRESSES
          name == :a ? toggle_dictation : send_words
          @pressed_at = @frame
        else
          choose(STEPS[name])
        end
      end
    end

    # Moves on past the tabs Claude Code is not in
    def choose(step)
      tab = @chosen
      TAB_COUNT.times do
        tab = (tab + step) % TAB_COUNT
        break if @tabs.present?(tab)
      end
      return unless @tabs.present?(tab)
      @chosen = tab
      @chose_at = @frame
      puts "choose #{tab + 1}"
      @tabs.seen(tab)
    end
  end
end

KnockBoard::App.new.run
