# Finds the serial port of the Adventure Board among the USB devices, so
# that another board that is connected is left alone. The firmware calls
# itself R2P2, and the one built for this app has a keyboard in it
module KnockBoard
  module BoardPort
    PRODUCT = '"USB Product Name" = "R2P2"'
    # The class of a keyboard or a mouse
    KEYBOARD = '"bInterfaceClass" = 3'

    def self.find
      return nil if Dir['/dev/cu.usbmodem*'].empty?
      # What ioreg prints, cut where each device begins
      devices = `ioreg -r -c IOUSBHostDevice -l -w0`.split(/^.*\+-o .*<class IOUSBHostDevice.*$/)
      board = devices.find { |device| device.include?(PRODUCT) && device.include?(KEYBOARD) }
      board && board.scan(/"IOCalloutDevice" = "([^"]+)"/).flatten.min
    end
  end
end
