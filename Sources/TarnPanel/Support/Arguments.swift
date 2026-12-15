import Foundation

/// What the agent asked for on the command line.
struct Arguments {
    var anchor: CGRect?
    var imports: [URL] = []
    var isBackground = false
    var snapshotDirectory: URL?

    init(_ arguments: [String]) {
        var rest = arguments.dropFirst()
        while let argument = rest.popFirst() {
            switch argument {
            case "--anchor":
                let n = (rest.popFirst() ?? "").split(separator: ",").compactMap { Double($0) }
                if n.count == 4 { anchor = CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
            case "--import":
                if let path = rest.popFirst() { imports.append(URL(fileURLWithPath: path)) }
            case "--background": isBackground = true
            case "--snapshot":
                if let path = rest.popFirst() { snapshotDirectory = URL(fileURLWithPath: path, isDirectory: true) }
            default: break
            }
        }
    }
}
