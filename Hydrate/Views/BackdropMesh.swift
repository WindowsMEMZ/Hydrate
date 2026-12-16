//
//  BackdropMesh.swift
//  Hydrate
//
//  Created by Closure on 12/14/26.
//

import Metal
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct BackdropMesh {
    private static let presets: Presets? = {
        guard let data = NSDataAsset(name: "BackdropMeshes")?.data else { return nil }
        return try? JSONDecoder().decode(Presets.self, from: data)
    }()
    
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let count: Int
    
    init?(device: MTLDevice, wide: Bool) {
        let side = wide ? 9 : 6
        guard let presets = Self.presets,
              let pair = (wide ? presets.wide : presets.compact).randomElement(),
              pair.count == 2, pair.allSatisfy({ $0.count == side * side * 2 }) else { return nil }
        var grid = (0..<(side * side)).map { index in
            let i = index * 2
            return SIMD4<Float>(pair[0][i], pair[0][i + 1], pair[1][i], pair[1][i + 1])
        }
        var size = side
        for _ in 0..<2 {
            grid = Self.subdivide(grid, size: size)
            size = size * 2 - 1
        }
        
        var vertices: [Vertex] = []
        var indices: [UInt16] = []
        for y in 0..<size {
            for x in 0..<size {
                let i = y * size + x
                let uv = SIMD2(Float(x), Float(y)) / Float(size - 1)
                vertices.append(.init(positions: grid[i] * 2 - 1, uv: uv))
                if x > 0, y > 0 {
                    let a = UInt16(i - size - 1)
                    let b = UInt16(i - 1)
                    indices.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1])
                }
            }
        }
        guard let vertexBuffer = device.makeBuffer(
            bytes: vertices, length: vertices.count * MemoryLayout<Vertex>.stride
        ), let indexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride
        ) else { return nil }
        self.vertices = vertexBuffer
        self.indices = indexBuffer
        count = indices.count
    }
    
    // Apply the cubic subdivision stencil along each axis, keeping the border on screen.
    private static func subdivide(_ grid: [SIMD4<Float>], size: Int) -> [SIMD4<Float>] {
        func refineRows(_ input: [SIMD4<Float>], rows: Int) -> [SIMD4<Float>] {
            var output: [SIMD4<Float>] = []
            output.reserveCapacity(rows * (2 * size - 1))
            for column in 0..<size {
                for row in 0..<rows {
                    let i = row * size + column
                    let center = input[i]
                    if column == 0 || column == size - 1 {
                        output.append(center)
                    } else {
                        output.append((input[i - 1] + center * 6 + input[i + 1]) / 8)
                    }
                }
                if column + 1 < size {
                    for row in 0..<rows {
                        let i = row * size + column
                        output.append((input[i] + input[i + 1]) * 0.5)
                    }
                }
            }
            return output
        }
        return refineRows(refineRows(grid, rows: size), rows: size * 2 - 1)
    }
    
    private struct Vertex {
        let positions: SIMD4<Float>
        let uv: SIMD2<Float>
    }
    
    private struct Presets: Decodable {
        let compact: [[[Float]]]
        let wide: [[[Float]]]
    }
}
