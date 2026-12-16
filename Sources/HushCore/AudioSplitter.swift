import Foundation

/// Cuts long recordings at pauses. Speech models skip words when given several minutes at once.
public enum AudioSplitter {
    /// `shortest` and `longest` are in seconds.
    public static func split(
        _ samples: [Float], rate: Int = 16_000, shortest: Int = 10, longest: Int = 25
    ) -> [ArraySlice<Float>] {
        var parts: [ArraySlice<Float>] = [], start = 0
        let window = rate * 3 / 10, hop = rate / 20
        while samples.count - start > longest * rate {
            var quietest = Float.infinity, cut = start + longest * rate
            for at in stride(from: start + shortest * rate, through: start + longest * rate - window, by: hop) {
                let energy = samples[at..<at + window].reduce(0) { $0 + $1 * $1 }
                if energy <= quietest {
                    quietest = energy
                    cut = at + window / 2
                }
            }
            parts.append(samples[start..<cut])
            start = cut
        }
        parts.append(samples[start...])
        return parts
    }
}
