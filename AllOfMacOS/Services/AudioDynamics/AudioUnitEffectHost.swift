import AOMCore
import Foundation
import Darwin
import AudioToolbox

/// One Audio Unit effect (a v2 component: Apple's AULowpass, AUPeakLimiter,
/// AUNBandEQ, AUDelay… or an installed third-party one) on an output's master
/// chain. Everything that can block or allocate — finding the component,
/// creating, configuring and initialising the instance, its state — happens
/// on a control thread; the render thread only copies into preallocated
/// buffers and calls AudioUnitRender. Stereo, 32-bit float, deinterleaved,
/// at the bus's 48 kHz, at most `maximumFrames` per call.
final class AudioUnitEffectHost {
    struct Choice: Equatable, Hashable, Sendable {
        var type: OSType
        var subtype: OSType
        var manufacturer: OSType
        var name: String = ""

        /// "aufx:lpas:appl" — the settings form.
        var key: String { [type, subtype, manufacturer].map(Self.fourCC).joined(separator: ":") }

        init(type: OSType = kAudioUnitType_Effect, subtype: OSType, manufacturer: OSType, name: String = "") {
            self.type = type; self.subtype = subtype; self.manufacturer = manufacturer; self.name = name
        }

        init?(key: String, name: String = "") {
            let parts = key.split(separator: ":").map(String.init)
            guard parts.count == 3, let type = Self.code(parts[0]), let subtype = Self.code(parts[1]),
                  let manufacturer = Self.code(parts[2]) else { return nil }
            self.init(type: type, subtype: subtype, manufacturer: manufacturer, name: name)
        }

        static func fourCC(_ value: OSType) -> String {
            String(bytes: [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) }, encoding: .macOSRoman) ?? "????"
        }

        static func code(_ text: String) -> OSType? {
            let bytes = Array(text.utf8)
            guard bytes.count == 4 else { return nil }
            return bytes.reduce(0) { $0 << 8 | OSType($1) }
        }

        var description: AudioComponentDescription {
            AudioComponentDescription(componentType: type, componentSubType: subtype,
                                      componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
        }
    }

    /// Settings: the output effect's component key, and its saved state.
    static let choiceKey = "AOMAudioMasterEffect"
    static let stateKey = "AOMAudioMasterEffectState"

    /// Hosts alive (tests check that swapped-out ones are released).
    private static let liveCount = AudioAtomicCounter()

    let choice: Choice
    let maximumFrames: Int
    private let unit: AudioUnit
    /// The block to process: left then right, `maximumFrames` each.
    private let input: UnsafeMutablePointer<Float>
    private let list: UnsafeMutableAudioBufferListPointer
    private var sampleTime: Double = 0
    private var frames = 0
    /// Render calls that failed (the block then passes dry).
    private let failures = AudioAtomicCounter()

    /// The effects installed on this Mac (control thread).
    static func installedEffects() -> [Choice] {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0,
                                                    componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
        var result: [Choice] = []
        var component = AudioComponentFindNext(nil, &description)
        while let current = component {
            var found = AudioComponentDescription()
            var name: Unmanaged<CFString>?
            if AudioComponentGetDescription(current, &found) == noErr,
               AudioComponentCopyName(current, &name) == noErr, let name {
                result.append(Choice(type: found.componentType, subtype: found.componentSubType,
                                     manufacturer: found.componentManufacturer, name: name.takeRetainedValue() as String))
            }
            component = AudioComponentFindNext(current, &description)
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Control thread. nil when the component is missing or refuses the format.
    init?(choice: Choice, sampleRate: Double = 48000, maximumFrames: Int = 512, state: Data? = nil) {
        var description = choice.description
        guard let component = AudioComponentFindNext(nil, &description) else { return nil }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let instance else { return nil }
        var format = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2,
            mBitsPerChannel: 32, mReserved: 0)
        var maximum = UInt32(maximumFrames)
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitSetProperty(instance, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, size) == noErr,
              AudioUnitSetProperty(instance, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, size) == noErr,
              AudioUnitSetProperty(instance, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                                   &maximum, 4) == noErr else {
            AudioComponentInstanceDispose(instance)
            return nil
        }
        self.choice = choice
        self.maximumFrames = maximumFrames
        unit = instance
        input = .allocate(capacity: maximumFrames * 2)
        input.initialize(repeating: 0, count: maximumFrames * 2)
        list = AudioBufferList.allocate(maximumBuffers: 2)
        for index in 0..<2 {
            list[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
        }
        Self.liveCount.add()
        var callback = AURenderCallbackStruct(inputProc: { refCon, _, _, _, frames, data in
            guard let data else { return noErr }
            Unmanaged<AudioUnitEffectHost>.fromOpaque(refCon)._withUnsafeGuaranteedRef {
                $0.provide(frames: Int(frames), into: data)
            }
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        guard AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                   UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
              AudioUnitInitialize(unit) == noErr else { return nil }
        if let state { restore(state) }
    }

    deinit {
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        input.deallocate()
        free(list.unsafeMutablePointer)
        Self.liveCount.add(UInt64.max) // -1
    }

    /// The instance, for an editor view (control thread only).
    var audioUnit: AudioUnit { unit }

    /// The component's name. 9.3.1: `choice` has none once it was read from
    /// the settings, and the editor's window had no title (control thread).
    var name: String {
        guard choice.name.isEmpty else { return choice.name }
        var description = choice.description
        var found: Unmanaged<CFString>?
        guard let component = AudioComponentFindNext(nil, &description), AudioComponentCopyName(component, &found) == noErr,
              let found else { return "Audio Unit Effect" }
        return found.takeRetainedValue() as String
    }

    /// The unit's state (kAudioUnitProperty_ClassInfo) as a property list.
    var state: Data? {
        var info: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &info, &size) == noErr,
              let info else { return nil }
        let list = info.takeRetainedValue()
        return try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }

    private func restore(_ data: Data) {
        guard let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return }
        var info: CFPropertyList = list as CFPropertyList
        // 7.38: a typed pointer to the reference (ClassInfo takes a CFPropertyListRef*).
        let status = withUnsafePointer(to: &info) {
            AudioUnitSetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, $0,
                                 UInt32(MemoryLayout<CFPropertyList>.size))
        }
        // 7.3.1 (audit AUD-10): a refused restore was silent.
        if status != noErr {
            GestureLog.shared.logFromAnyThread("An audio effect's saved settings weren't restored (OSStatus \(status))", level: .error)
        }
    }

    /// Render thread: the unit pulls the block it is given.
    func provide(frames count: Int, into data: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(data)
        let copied = min(count, frames)
        for index in 0..<buffers.count {
            let source = input + (index == 0 ? 0 : maximumFrames)
            if let destination = buffers[index].mData {
                let capacity = Int(buffers[index].mDataByteSize) / 4
                let n = min(copied, capacity)
                memcpy(destination, source, n * 4)
                if capacity > n { memset(destination + n * 4, 0, (capacity - n) * 4) }
            } else {
                buffers[index].mData = UnsafeMutableRawPointer(source)
                buffers[index].mDataByteSize = UInt32(copied * 4)
            }
        }
    }

    /// Render thread, in place. On failure the block stays dry.
    @discardableResult
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames count: Int) -> Bool {
        guard count > 0, count <= maximumFrames else { return false }
        memcpy(input, left, count * 4)
        memcpy(input + maximumFrames, right, count * 4)
        frames = count
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: UnsafeMutableRawPointer(left))
        list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: UnsafeMutableRawPointer(right))
        var flags = AudioUnitRenderActionFlags(rawValue: 0)
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = sampleTime
        stamp.mFlags = .sampleTimeValid
        let status = AudioUnitRender(unit, &flags, &stamp, 0, UInt32(count), list.unsafeMutablePointer)
        sampleTime += Double(count)
        var finite = status == noErr
        if finite {
            for index in 0..<count where !left[index].isFinite || !right[index].isFinite { finite = false; break }
        }
        guard finite else {
            memcpy(left, input, count * 4)
            memcpy(right, input + maximumFrames, count * 4)
            failures.add()
            return false
        }
        return true
    }
}
