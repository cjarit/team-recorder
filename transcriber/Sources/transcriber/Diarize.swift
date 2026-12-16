import CoreML
import FluidAudio
import Foundation

func diarize(_ url: URL) async throws -> [Turn] {
    let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuAndNeuralEngine
    try await manager.prepareModels(configuration: configuration)
    let result = try await manager.process(url)
    return result.segments.map {
        Turn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId)
    }
}
