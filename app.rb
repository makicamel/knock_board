# Knocker: an Adventure Board that is the way in to Claude Code.
#
#   A            start or stop dictation (right Command twice)
#   B            Enter
#   left, right  choose a tab (Command and a digit), up to 8
#   up           go to the tab whose number is on the LEDs
#
# The Mac sends lines such as "tab2 done" over the serial port. A state is
# working, waiting (for a permission), done or idle. When a tab is waiting for
# a person (done or waiting), its number fills the LEDs and a sound plays.
# A working tab is only a faint dot on the bottom row.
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

module Knocker
  # iTerm's Command 9 means the last tab, so digits reach 8 tabs
  TAB_COUNT = 8

  module Keyboard
    # Modifiers are bits in the HID report, not keycodes
    COMMAND = 0x08
    RIGHT_COMMAND = 0x80

    def self.tap(modifier, keycode)
      USB::HID.keyboard_send(modifier, keycode)
      sleep_ms 20
      USB::HID.keyboard_release
      sleep_ms 40
    end

    def self.toggle_dictation
      tap(RIGHT_COMMAND, 0)
      tap(RIGHT_COMMAND, 0)
    end

    def self.enter
      tap(0, USB::HID::Keycode::KC_ENTER)
    end

    def self.choose_tab(tab)
      tap(COMMAND, USB::HID::Keycode::KC_1 + tab)
    end
  end

  class Tabs
    def initialize
      @states = []
      TAB_COUNT.times { @states << 'idle' }
    end

    # Returns the new state when it changed
    def update(line)
      words = line.strip.split(' ')
      tab = words[0].to_s[3..].to_i - 1
      state = words[1].to_s
      return nil if tab < 0 || TAB_COUNT <= tab || @states[tab] == state
      @states[tab] = state
      [tab, state]
    end

    def working?(tab)
      @states[tab] == 'working'
    end

    def permission?(tab)
      @states[tab] == 'waiting'
    end

    def waiting_for_person
      tabs = []
      TAB_COUNT.times { |tab| tabs << tab if @states[tab] == 'done' || @states[tab] == 'waiting' }
      tabs
    end

    def seen(tab)
      @states[tab] = 'idle' if @states[tab] == 'done' || @states[tab] == 'waiting'
    end
  end

  class Display
    # 3 by 5 dots a digit, three bits a row, top row first; drawn three times as large
    DIGITS = [
      0b010_110_010_010_111, 0b111_001_111_100_111, 0b111_001_111_001_111, 0b101_101_111_001_001,
      0b111_100_111_001_111, 0b111_100_111_101_111, 0b111_001_001_001_001, 0b111_101_111_101_111
    ]

    def initialize(matrix)
      @matrix = matrix
      @matrix.brightness = 2
    end

    def draw(tabs, frame, notice: nil, chosen: nil, dictating: false)
      @matrix.clear_drawing
      blink = (frame / 5) % 2 == 0
      if notice
        if tabs.permission?(notice)
          digit(notice, 0xFF) if blink
        else
          digit(notice, (frame / 16) % 2 == 0 ? 0xFF : 0x70)
        end
      elsif chosen
        digit(chosen, 0x30)
      end
      TAB_COUNT.times { |tab| @matrix.set_pixel(tab * 2, 15, 0x10) if tabs.working?(tab) }
      @matrix.draw_rect(15, 0, 1, 15, blink ? 0xFF : 0x40) if dictating
      @matrix.blit
      @matrix.show
    end

    def clear
      @matrix.clear
      @matrix.show
    end

    private

    def digit(tab, level)
      shape = DIGITS[tab]
      15.times do |i|
        @matrix.draw_rect(3 + (i % 3) * 3, (i / 3) * 3, 3, 3, level) if (shape >> (14 - i)) & 1 == 1
      end
    end
  end

  class App
    # Each tab finishes on its own pitch
    TUNES = ['ce', 'df', 'eg', 'fa', 'gb', 'a>c', 'b>d', '>ce']
    FRAMES_PER_NOTICE = 50
    FRAMES_TO_SHOW_CHOICE = 40

    def initialize
      @display = Display.new(AdventureBoard.matrix)
      @buttons = AdventureBoard.buttons
      @speaker = AdventureBoard.speaker
      @tabs = Tabs.new
      @chosen = 0
      @chosen_at = -FRAMES_TO_SHOW_CHOICE
      @dictating = false
      @frame = 0
      @input = ''
      @running = true
    end

    def run
      STDIN.raw!
      @speaker.reset
      puts 'ready'
      while @running
        read_serial
        waiting = @tabs.waiting_for_person
        notice = waiting.empty? ? nil : waiting[(@frame / FRAMES_PER_NOTICE) % waiting.size]
        notice = nil if handle_buttons(notice)
        chosen = @frame - @chosen_at < FRAMES_TO_SHOW_CHOICE ? @chosen : nil
        @display.draw(@tabs, @frame, notice: notice, chosen: chosen, dictating: @dictating)
        @frame += 1
        sleep_ms 30
      end
    ensure
      # The amplifier stays on after a sound and hisses until it is stopped
      @speaker.stop
      @display.clear
    end

    private

    def read_serial
      chunk = STDIN.read_nonblock(32)
      return if chunk.nil? || chunk.empty?
      # Ctrl-C does not interrupt in raw mode
      @running = false if chunk.include?("\x03")
      @input << chunk
      while (i = @input.index("\n"))
        changed = @tabs.update(@input[0, i])
        @input = @input[(i + 1)..] || ''
        announce(changed[0], changed[1]) if changed
      end
    end

    def announce(tab, state)
      @speaker.play_mml('t220 o5 l16 ' + TUNES[tab]) if state == 'done'
      @speaker.play_mml('t220 o4 l16 aa') if state == 'waiting'
    end

    # Returns true when a tab was chosen
    def handle_buttons(notice)
      go = nil
      @buttons.each_press do |name|
        case name
        when :left
          go = (@chosen + TAB_COUNT - 1) % TAB_COUNT
        when :right
          go = (@chosen + 1) % TAB_COUNT
        when :up
          go = notice
        when :a
          Keyboard.toggle_dictation
          @dictating = !@dictating
        when :b
          Keyboard.enter
        end
      end
      return false unless go
      @chosen = go
      @chosen_at = @frame
      Keyboard.choose_tab(go)
      @tabs.seen(go)
      true
    end
  end
end

Knocker::App.new.run
