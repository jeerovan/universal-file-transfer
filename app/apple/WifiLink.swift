import Foundation
import Network

// Monitor each LAN transport independently of the default internet route.
final class LanLinks {
  private let monitors = [
    NWPathMonitor(requiredInterfaceType: .wifi),
    NWPathMonitor(requiredInterfaceType: .wiredEthernet),
  ]

  init() {
    monitors.forEach { $0.start(queue: .main) }
  }

  deinit { monitors.forEach { $0.cancel() } }

  func addresses() -> [String] {
    let names = Set(monitors.flatMap { $0.currentPath.availableInterfaces }
      .filter { $0.type == .wifi || ($0.type == .wiredEthernet && $0.name.hasPrefix("en")) }
      .map { $0.name })
    var links = [String]()
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let head = list else { return [] }
    defer { freeifaddrs(head) }
    var next: UnsafeMutablePointer<ifaddrs>? = head
    while let item = next?.pointee {
      next = item.ifa_next
      guard let addr = item.ifa_addr, let mask = item.ifa_netmask,
            addr.pointee.sa_family == UInt8(AF_INET),
            item.ifa_flags & UInt32(IFF_UP) != 0,
            item.ifa_flags & UInt32(IFF_RUNNING) != 0,
            names.contains(String(cString: item.ifa_name)) else { continue }
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer,
                        socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
      let prefix = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
        $0.pointee.sin_addr.s_addr.nonzeroBitCount
      }
      links.append("\(String(cString: buffer))/\(prefix)")
    }
    return links
  }
}
