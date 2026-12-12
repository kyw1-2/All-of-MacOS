import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// The Capture Text recognition pipeline.
//
// TextSniper 1.12 (see the REA spec) hands Vision every supported language
// with the user's primary language first, and switches to VisionKit Live
// Text for Chinese/Japanese/Korean. Measured on this OS, Vision's accurate
// recogniser still reads essentially one script family per pass — the first
// language decides — so a single pass garbles mixed Korean/Japanese/Chinese
// lines. AOM therefore runs:
//
//   1. a discovery pass with automatic language detection,
//   2. one pass per script group present (Hangul, Japanese, Chinese, Latin…),
//   3. an inverted pass for light-on-dark captures, all on an adaptively
//      upscaled image when the text is small,
//   4. VisionKit Live Text concurrently,
//
// and fuses them token by token: each pass votes with its confidence weighted
// by how plausible the token's script is for that pass, and Live Text votes
// for the alternatives its transcript contains. Geometry from the Vision
// passes then drives reading order, columns and paragraph re-flow.

// MARK: - Fusion (pure)

// MARK: - Engine

// MARK: - Image tools
