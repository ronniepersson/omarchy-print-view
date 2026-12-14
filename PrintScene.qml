import QtQuick
import QtQuick3D
import QtQuick3D.Helpers
import qs.Commons

// The print in 3D: what is printed solid in the accent colour, what is still to come faint. Draws either a
// model's triangles (normals given) or toolpath lines (no normals). Loaded through a Loader, so the widget
// still works where Qt Quick 3D is not installed.
View3D {
  id: view

  property bool lines: false
  property var printedPositions: []
  property var printedNormals: []
  property var restPositions: []
  property var restNormals: []
  property real modelSize: 1
  property bool spinning: false
  property color accent: "orange"
  property color ghost: "white"

  environment: SceneEnvironment {
    backgroundMode: SceneEnvironment.Transparent
    antialiasingMode: SceneEnvironment.MSAA
    antialiasingQuality: SceneEnvironment.High
  }

  PerspectiveCamera {
    readonly property real dist: Math.max(1, view.modelSize) * 1.75
    position: Qt.vector3d(0, dist * 0.35, dist)
    eulerRotation.x: -19.3
    clipNear: 1
    clipFar: 100000
  }

  DirectionalLight { eulerRotation.x: -45; eulerRotation.y: -35; brightness: 1.1 }
  DirectionalLight { eulerRotation.x: 20; eulerRotation.y: 150; brightness: 0.35 }

  Node {
    // Constant motion, so linear; still when animations are off.
    NumberAnimation on eulerRotation.y {
      from: 0
      to: 360
      duration: 24000
      loops: Animation.Infinite
      running: view.spinning && Style.duration(1000) > 0
    }

    Model {
      geometry: ProceduralMesh {
        primitiveMode: view.lines ? ProceduralMesh.Lines : ProceduralMesh.Triangles
        positions: view.printedPositions
        normals: view.lines ? [] : view.printedNormals
      }
      materials: PrincipledMaterial {
        baseColor: view.accent
        roughness: 0.55
        lighting: view.lines ? PrincipledMaterial.NoLighting : PrincipledMaterial.FragmentLighting
        cullMode: Material.NoCulling
      }
    }

    Model {
      geometry: ProceduralMesh {
        primitiveMode: view.lines ? ProceduralMesh.Lines : ProceduralMesh.Triangles
        positions: view.restPositions
        normals: view.lines ? [] : view.restNormals
      }
      materials: PrincipledMaterial {
        baseColor: view.ghost
        opacity: view.lines ? 0.22 : 0.14
        alphaMode: PrincipledMaterial.Blend
        lighting: PrincipledMaterial.NoLighting
        cullMode: Material.NoCulling
        depthDrawMode: Material.NeverDepthDraw
      }
    }
  }
}
