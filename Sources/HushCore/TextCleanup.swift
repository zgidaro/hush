import Foundation

/// Cleans up a transcript. The rules in `Fillers.swift` remove what means nothing. The AI is only asked when you
/// correct yourself, and `Corrections.swift` checks its answer.
public enum TextCleanup {
    /// Speech models can mark sounds as "[BLANK_AUDIO]" or "(music)". Line breaks become spaces, because typing
    /// one could send a half-finished chat message or run a terminal command.
    public static func normalize(_ raw: String) -> String {
        let sounds = "music|silence|applause|laughter|laughs|coughs?|sighs?|clears throat|inaudible|blank[_ ]audio"
        let noise = #"\[[^\]]*\]|\((?i:"# + sounds + #")[^)]*\)|[♪♫]"#
        let invisible = CharacterSet.controlCharacters.union(.newlines)
        let text = raw.replacingOccurrences(of: noise, with: " ", options: .regularExpression).unicodeScalars.map {
            invisible.contains($0) ? " " : Character($0)
        }
        return String(text).split(separator: " ").joined(separator: " ")
    }

    static func capitalizeSentences(_ text: String) -> String {
        var out = "", startsSentence = true, sentenceEnded = false
        for character in text {
            if character.isLetter || character.isNumber {
                out += startsSentence ? character.uppercased() : String(character)
                startsSentence = false
                sentenceEnded = false
            } else {
                if ".!?".contains(character) {
                    sentenceEnded = true
                } else if character.isWhitespace, sentenceEnded {
                    startsSentence = true
                }
                out.append(character)
            }
        }
        return out
    }
}
