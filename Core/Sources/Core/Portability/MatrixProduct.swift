#if canImport(Accelerate)
import Accelerate
#endif

/// The two products the neural scorer makes, on row-major matrices
enum MatrixProduct {
    // The arguments of BLAS's sgemm and sgemv, which these stand for
    // swiftlint:disable function_parameter_count
    /// `result` (rows × out) = `inputs` (rows × columns) · `weights`ᵀ (columns × out), added to what `result` holds when
    /// `adding`
    static func multiply(_ inputs: [Float], rows: Int, columns: Int, transposed weights: [Float], out: Int, adding: Bool, into result: inout [Float]) {
        #if canImport(Accelerate)
        cblas_sgemm(
            CblasRowMajor, CblasNoTrans, CblasTrans, Int32(rows), Int32(out), Int32(columns), 1,
            inputs, Int32(columns), weights, Int32(columns), adding ? 1 : 0, &result, Int32(out)
        )
        #else
        inputs.withUnsafeBufferPointer { inputs in
            weights.withUnsafeBufferPointer { weights in
                result.withUnsafeMutableBufferPointer { result in
                    for row in 0 ..< rows {
                        for unit in 0 ..< out {
                            let sum = Self.dot(inputs, row * columns, weights, unit * columns, count: columns)
                            result[row * out + unit] = adding ? result[row * out + unit] + sum : sum
                        }
                    }
                }
            }
        }
        #endif
    }

    /// `result` = `matrix` (rows × columns) · `vector`, added to what `result` holds when `adding`
    static func multiply(_ matrix: [Float], rows: Int, columns: Int, vector: [Float], adding: Bool, into result: inout [Float]) {
        #if canImport(Accelerate)
        cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(rows), Int32(columns), 1, matrix, Int32(columns), vector, 1, adding ? 1 : 0, &result, 1)
        #else
        matrix.withUnsafeBufferPointer { matrix in
            vector.withUnsafeBufferPointer { vector in
                result.withUnsafeMutableBufferPointer { result in
                    for row in 0 ..< rows {
                        let sum = Self.dot(matrix, row * columns, vector, 0, count: columns)
                        result[row] = adding ? result[row] + sum : sum
                    }
                }
            }
        }
        #endif
    }

    // swiftlint:enable function_parameter_count

    #if !canImport(Accelerate)
    /// Eight sums at once, which the compiler turns into vector instructions
    private static func dot(_ a: UnsafeBufferPointer<Float>, _ aStart: Int, _ b: UnsafeBufferPointer<Float>, _ bStart: Int, count: Int) -> Float {
        var sums = SIMD8<Float>.zero
        var index = 0
        while index + 8 <= count {
            var left = SIMD8<Float>.zero, right = SIMD8<Float>.zero
            for lane in 0 ..< 8 {
                left[lane] = a[aStart + index + lane]
                right[lane] = b[bStart + index + lane]
            }
            sums += left * right
            index += 8
        }
        var sum = sums.sum()
        while index < count {
            sum += a[aStart + index] * b[bStart + index]
            index += 1
        }
        return sum
    }
    #endif
}
