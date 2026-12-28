import Foundation
import Network

// A Wi-Fi-specific path also works when the device uses cellular for internet.
final class WifiLink {
  private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)

  init() {
    monitor.start(queue: .main)
  }

  deinit { monitor.cancel() }

  func address() -> String? {
    let wifi = monitor.currentPath.availableInterfaces.filter { $0.type == .wifi }.map { $0.name }
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let head = list else { return nil }
    defer { freeifaddrs(head) }
    var next: UnsafeMutablePointer<ifaddrs>? = head
    while let item = next?.pointee {
      next = item.ifa_next
      guard let addr = item.ifa_addr, let mask = item.ifa_netmask,
            addr.pointee.sa_family == UInt8(AF_INET),
            item.ifa_flags & UInt32(IFF_RUNNING) != 0,
            wifi.contains(String(cString: item.ifa_name)) else { continue }
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer,
                        socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
      let prefix = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
        $0.pointee.sin_addr.s_addr.nonzeroBitCount
      }
      return "\(String(cString: buffer))/\(prefix)"
    }
    return nil
  }
}
