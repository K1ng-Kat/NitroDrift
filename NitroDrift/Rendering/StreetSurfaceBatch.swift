import SceneKit

/// Paint and sidewalk shaders work in metres, with no texture atlas. Batch
/// their static geometry by material and street tile, retaining frustum culling
/// and the exact material objects used by the night and reflection passes.
final class StreetSurfaceBatch {
    private struct Key: Hashable {
        let tileX: Int
        let tileZ: Int
        let material: ObjectIdentifier
    }

    private final class Tile {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt16] = []
        let material: SCNMaterial
        init(_ material: SCNMaterial) { self.material = material }

        func face(_ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3, _ d: SCNVector3, _ normal: SCNVector3) {
            let i = UInt16(vertices.count)
            vertices.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: [normal, normal, normal, normal])
            indices.append(contentsOf: [i, i + 1, i + 2, i, i + 2, i + 3])
        }
    }
    private var tiles: [Key: Tile] = [:]

    func add(width: Double, height: Double, length: Double, at p: SCNVector3, material: SCNMaterial) {
        let key = Key(tileX: Int((p.x / 150).rounded()), tileZ: Int((p.z / 150).rounded()),
                      material: ObjectIdentifier(material))
        let tile = tiles[key, default: Tile(material)]
        tiles[key] = tile
        let w = Float(width * 0.5), h = Float(height * 0.5), l = Float(length * 0.5)
        let a = SCNVector3(p.x - w, p.y + h, p.z - l)
        let b = SCNVector3(p.x - w, p.y + h, p.z + l)
        let c = SCNVector3(p.x + w, p.y + h, p.z + l)
        let d = SCNVector3(p.x + w, p.y + h, p.z - l)
        tile.face(a, b, c, d, SCNVector3(0, 1, 0))
        guard material.name != "roadPaint" else { return }
        let e = SCNVector3(a.x, p.y - h, a.z)
        let f = SCNVector3(b.x, p.y - h, b.z)
        let g = SCNVector3(c.x, p.y - h, c.z)
        let j = SCNVector3(d.x, p.y - h, d.z)
        tile.face(a, e, f, b, SCNVector3(-1, 0, 0))
        tile.face(b, f, g, c, SCNVector3(0, 0, 1))
        tile.face(c, g, j, d, SCNVector3(1, 0, 0))
        tile.face(d, j, e, a, SCNVector3(0, 0, -1))
    }

    func install(in scene: SCNScene) {
        for tile in tiles.values {
            let geometry = SCNGeometry(sources: [
                SCNGeometrySource(vertices: tile.vertices), SCNGeometrySource(normals: tile.normals)
            ], elements: [SCNGeometryElement(indices: tile.indices, primitiveType: .triangles)])
            geometry.firstMaterial = tile.material
            let node = SCNNode(geometry: geometry)
            if tile.material.name == "roadPaint" {
                node.categoryBitMask = PlanarRoadReflection.mainViewOnly
                node.castsShadow = false
            }
            scene.rootNode.addChildNode(node)
        }
    }
}
