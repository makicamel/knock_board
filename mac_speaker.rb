# Makes the sounds of the board on the Mac, for when the board is not
# connected. The tunes are those of app.rb, and are read the way the board
# reads them: from the sixth octave at 160 beats a minute, sixteenth notes
# unless a note says otherwise. The board plays a triangle wave at one
# loudness, which is harsh from the speakers of a Mac, so here a note is a
# sine wave that starts gently and dies away, like a struck bar
module KnockBoard
  class MacSpeaker
    # The same as TUNES in app.rb
    TUNES = ['egeg', 'fafa', 'gbgb', 'a>c<a>c', 'b>d<b>d', '>cece', '>dfdf', '>egeg']
    WAITING_TUNE = '<<a8a8a8'
    SAMPLES_A_SECOND = 44_100
    SECONDS_A_WHOLE_NOTE = 240.0 / 160
    SEMITONES_FROM_A = { 'c' => -9, 'd' => -7, 'e' => -5, 'f' => -4, 'g' => -2, 'a' => 0, 'b' => 2 }
    # Of the loudest a file can be
    VOLUME = 0.25
    # A note that starts or ends at full height clicks
    RISE_SAMPLES = 400
    FALL_SAMPLES = 600
    # How much of its loudness a note has lost after a sixteenth
    FADED_IN_A_SIXTEENTH = 0.6

    def announce(tab, state)
      tune = TUNES[tab - 1] if state == 'done'
      tune = WAITING_TUNE if state == 'waiting'
      return unless tune
      # A file for each sound, so that two tabs can sound at once
      path = "/tmp/knock_board_#{state}#{tab}.wav"
      File.binwrite(path, wav(samples(tune)))
      Process.detach(spawn('afplay', path))
    end

    private

    def samples(tune)
      octave = 6
      tune.scan(/[<>]|[a-g]\d*/).flat_map do |word|
        if word == '>'
          octave += 1
          next []
        end
        if word == '<'
          octave -= 1
          next []
        end
        # The a of the fourth octave is 440 Hz
        frequency = 440.0 * 2**(octave - 4 + SEMITONES_FROM_A[word[0]] / 12.0)
        note(frequency, SECONDS_A_WHOLE_NOTE / (word.size == 1 ? 16 : word[1..].to_i))
      end
    end

    def note(frequency, seconds)
      count = (seconds * SAMPLES_A_SECOND).round
      sixteenth = SECONDS_A_WHOLE_NOTE / 16 * SAMPLES_A_SECOND
      Array.new(count) do |i|
        height = Math.sin(2 * Math::PI * frequency * i / SAMPLES_A_SECOND)
        edge = [i / RISE_SAMPLES.to_f, (count - 1 - i) / FALL_SAMPLES.to_f, 1].min
        dying_away = (1 - FADED_IN_A_SIXTEENTH)**(i / sixteenth)
        (height * edge * dying_away * VOLUME * 32_767).round
      end
    end

    # One channel of 16 bits a sample
    def wav(samples)
      data = samples.pack('s<*')
      header = ['RIFF', 36 + data.bytesize, 'WAVE', 'fmt ', 16, 1, 1, SAMPLES_A_SECOND, SAMPLES_A_SECOND * 2, 2, 16, 'data', data.bytesize]
      header.pack('a4Va4a4VvvVVvva4V') + data
    end
  end
end
