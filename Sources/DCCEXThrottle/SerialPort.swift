// USB serial link to an EX-CommandStation (Arduino Mega/Uno/Nano, ESP32 etc.).
// The firmware talks the same native protocol on USB as over WiFi/Ethernet, at 115200 baud
// (SerialManager.cpp: USB_SERIAL.begin(115200)).

import Foundation
import Darwin

struct SerialDevice: Identifiable, Hashable {
    var id: String { path }
    let path: String          // /dev/cu.usbmodem14101
    var name: String {        // friendlier label
        let base = (path as NSString).lastPathComponent.replacingOccurrences(of: "cu.", with: "")
        if base.contains("usbmodem") { return "\(base)  (Arduino / native USB)" }
        if base.lowercased().contains("usbserial") || base.contains("wchusbserial") || base.contains("SLAB") {
            return "\(base)  (USB-serial adapter, e.g. CH340 / CP210x)"
        }
        return base
    }

    /// USB serial ports present now. Bluetooth and debug ports are left out.
    static func list() -> [SerialDevice] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return names
            .filter { $0.hasPrefix("cu.") }
            .filter { n in
                let l = n.lowercased()
                return l.contains("usb") || l.contains("slab") || l.contains("wch")
            }
            .sorted()
            .map { SerialDevice(path: "/dev/" + $0) }
    }
}

final class SerialPort {
    enum OpenError: LocalizedError {
        case open(String, Int32)
        case configure(String)
        var errorDescription: String? {
            switch self {
            case let .open(path, e):
                if e == EBUSY { return "\(path) is in use – close the Arduino IDE Serial Monitor or any other program using it" }
                if e == ENOENT { return "\(path) is not there – is the Arduino plugged in?" }
                return "Cannot open \(path): \(String(cString: strerror(e)))"
            case let .configure(m): return m
            }
        }
    }

    let path: String
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue: DispatchQueue
    var onData: ((Data) -> Void)?
    var onClose: ((String) -> Void)?

    init(path: String, queue: DispatchQueue) {
        self.path = path
        self.queue = queue
    }

    func open(baud: speed_t = speed_t(B115200)) throws {
        let f = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else { throw OpenError.open(path, errno) }
        // TIOCEXCL = _IO('t', 13): exclusive access. (Function-like macro, so not imported into Swift.)
        if ioctl(f, UInt(0x2000_740D)) == -1 {
            let e = errno; Darwin.close(f); throw OpenError.open(path, e)
        }
        var t = termios()
        guard tcgetattr(f, &t) == 0 else { Darwin.close(f); throw OpenError.configure("Cannot read serial settings") }
        cfmakeraw(&t)
        cfsetispeed(&t, baud)
        cfsetospeed(&t, baud)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD | HUPCL)
        t.c_cflag &= ~tcflag_t(CCTS_OFLOW | CRTS_IFLOW)   // no hardware flow control
        guard tcsetattr(f, TCSANOW, &t) == 0 else { Darwin.close(f); throw OpenError.configure("Cannot set 115200 baud") }
        tcflush(f, TCIOFLUSH)
        fd = f

        let src = DispatchSource.makeReadSource(fileDescriptor: f, queue: queue)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { Darwin.close(f) }
        source = src
        src.resume()
    }

    private func readAvailable() {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        if n > 0 {
            onData?(Data(buf[0..<n]))
        } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
            let reason = n == 0 ? "USB cable unplugged or board reset" : String(cString: strerror(errno))
            close()
            onClose?(reason)
        }
    }

    func write(_ data: Data) {
        let f = fd
        guard f >= 0 else { return }
        queue.async {
            data.withUnsafeBytes { raw in
                guard var p = raw.baseAddress else { return }
                var left = raw.count
                var spins = 0
                while left > 0 && spins < 200 {
                    let w = Darwin.write(f, p, left)
                    if w > 0 { left -= w; p += w; spins = 0 }
                    else if errno == EAGAIN { usleep(2000); spins += 1 }
                    else { break }
                }
            }
        }
    }

    func close() {
        guard fd >= 0 else { return }
        fd = -1
        source?.cancel()
        source = nil
    }

    deinit { close() }
}
