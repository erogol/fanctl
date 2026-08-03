// OCR a rendered fixture PNG with the macOS Vision framework and print every
// recognised line with its normalised bounding box. Used to verify that the
// expected UI copy is actually visible and not clipped at a panel edge.
//
//   swift Scripts/ocr_shot.swift <png-path>
import Foundation
import AppKit
import Vision

let args = CommandLine.arguments
guard args.count > 1 else {
    fputs("usage: ocr_shot.swift <png-path>\n", stderr)
    exit(2)
}
let path = args[1]
guard let image = NSImage(contentsOfFile: path),
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let cgImage = rep.cgImage else {
    fputs("ERROR: could not load \(path)\n", stderr)
    exit(1)
}

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.usesLanguageCorrection = false

let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
do {
    try handler.perform([request])
} catch {
    fputs("ERROR: OCR failed: \(error)\n", stderr)
    exit(1)
}

let observations = request.results ?? []
print("FILE \(path) pixels=\(cgImage.width)x\(cgImage.height) lines=\(observations.count)")
for observation in observations {
    guard let candidate = observation.topCandidates(1).first else { continue }
    let box = observation.boundingBox
    let flags = (box.maxX > 0.995 ? "EDGE_RIGHT " : "") + (box.minX < 0.005 ? "EDGE_LEFT " : "")
    let coords = String(
        format: "x=%.3f..%.3f y=%.3f..%.3f",
        box.minX, box.maxX, box.minY, box.maxY
    )
    print("  \(coords) \(flags)| \(candidate.string)")
}