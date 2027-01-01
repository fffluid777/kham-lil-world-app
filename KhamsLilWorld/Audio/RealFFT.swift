import Accelerate

/// A small wrapper around Accelerate's FFT. Bins are packed the way Accelerate does it:
/// bin 0 holds the constant part in `re` and the very top frequency in `im`.
final class RealFFT {
    let size: Int
    var re: [Float]
    var im: [Float]
    private let log2n: vDSP_Length
    private let setup: FFTSetup

    /// `size` must be a power of two.
    init(size: Int) {
        self.size = size
        log2n = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        re = [Float](repeating: 0, count: size / 2)
        im = [Float](repeating: 0, count: size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func forward(_ x: [Float]) {
        let half = vDSP_Length(size / 2)
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                x.withUnsafeBufferPointer { p in
                    p.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                        vDSP_ctoz($0, 2, &split, 1, half)
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }
    }

    /// Undoes `forward`, at the original loudness.
    func inverse(into x: inout [Float]) {
        let half = vDSP_Length(size / 2)
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                x.withUnsafeMutableBufferPointer { p in
                    p.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                        vDSP_ztoc(&split, 1, $0, 2, half)
                    }
                }
            }
        }
        var scale = 1 / Float(2 * size)
        x.withUnsafeMutableBufferPointer { p in
            vDSP_vsmul(p.baseAddress!, 1, &scale, p.baseAddress!, 1, vDSP_Length(size))
        }
    }
}
