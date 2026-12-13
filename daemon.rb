#!/usr/bin/env ruby
# Sends the lines notify.rb writes to the board over USB serial. Several tabs
# opening the serial port at once would collide, so only this opens it.
#   ruby daemon.rb [/dev/cu.usbmodemXXXX]
module Knocker
  class Daemon
    FIFO = '/tmp/knocker.fifo'

    def initialize(port)
      @port = port || Dir['/dev/cu.usbmodem*'].min || abort('No board found')
    end

    def run
      $stdout.sync = true
      system('mkfifo', FIFO) unless File.pipe?(FIFO)
      serial = open_serial
      # Read-write, so that the pipe stays open when no writer is left
      fifo = File.open(FIFO, File::RDWR)
      puts "Sending to #{@port}. Ctrl-C to stop"
      loop do
        readable, = IO.select([fifo, serial])
        print serial.read_nonblock(4096, exception: false).to_s if readable.include?(serial)
        next unless readable.include?(fifo)
        line = fifo.gets
        puts "-> #{line}"
        serial.syswrite(line)
      end
    end

    private

    def open_serial
      serial = File.open(@port, File::RDWR | File::NOCTTY | File::NONBLOCK)
      # macOS restores the settings on close, so set them after opening
      system('stty', '-f', @port, '115200', 'raw', '-echo', 'clocal') || abort('stty failed')
      serial.sync = true
      serial
    end
  end
end

Knocker::Daemon.new(ARGV[0]).run
