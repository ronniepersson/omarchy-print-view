import QtQuick
import QtQuick3D
import QtQuick3D.Helpers
import qs.Commons

// The print in 3D, standing on a faint bed: what is printed solid and lit in the accent colour, the layer
// just printed bright, and what is still to come faint. The rest is lines for a toolpath, a see-through
// surface for a model. Loaded through a Loader, so the widget works where Qt Quick 3D is not installed.
View3D {
  id: view

  // Drawn straight into the window's scene graph. The default offscreen mode crashed omarchy-shell
  // (Qt Quick 3D 6.12.1, an assert in QSSGGlobalRenderNodeData::updateGlobalState) in a popup.
  renderMode: View3D.Inline

  property bool restAsLines: false
  property var printedPositions: []
  property var printedNormals: []
  property var currentPositions: []
  property var currentNormals: []
  property var restPositions: []
  property var restNormals: []
  property real modelSize: 1
  property real modelHeight: 1
  property bool spinning: false
  property color accent: "orange"
  property color highlight: "white"
  property color ghost: "white"

  environment: SceneEnvironment {
    backgroundMode: SceneEnvironment.Transparent
    antialiasingMode: SceneEnvironment.MSAA
    antialiasingQuality: SceneEnvironment.High
  }

  PerspectiveCamera {
    readonly property real dist: Math.max(1, view.modelSize) * 1.8
    position: Qt.vector3d(0, dist * 0.47, dist * 0.88)
    eulerRotation.x: -28
    clipNear: 0.5
    clipFar: 100000

    // On the camera, from up and to the left, so whatever faces the viewer is lit as the part turns.
    DirectionalLight { eulerRotation.x: -20; eulerRotation.y: -45; brightness: 0.75 }
  }

  // From above for the tops, and a faint fill so no side goes black.
  DirectionalLight { eulerRotation.x: -80; brightness: 0.35 }
  DirectionalLight { eulerRotation.x: -10; eulerRotation.y: 60; brightness: 0.2 }

  Node {
    // Constant motion, so linear; still when animations are off.
    NumberAnimation on eulerRotation.y {
      from: 0
      to: 360
      duration: 30000
      loops: Animation.Infinite
      running: view.spinning && Style.duration(1000) > 0
    }

    // The bed, a little wider than the print.
    Model {
      source: "#Rectangle"
      eulerRotation.x: -90
      y: -view.modelHeight / 2 - 0.05
      scale: Qt.vector3d(view.modelSize * 0.013, view.modelSize * 0.013, 1)
      materials: PrincipledMaterial {
        baseColor: view.ghost
        opacity: 0.05
        alphaMode: PrincipledMaterial.Blend
        lighting: PrincipledMaterial.NoLighting
        cullMode: Material.NoCulling
      }
    }

    Model {
      geometry: ProceduralMesh {
        positions: view.printedPositions
        normals: view.printedNormals
      }
      materials: PrincipledMaterial {
        baseColor: view.accent
        roughness: 0.6
        cullMode: Material.NoCulling
      }
    }

    Model {
      geometry: ProceduralMesh {
        positions: view.currentPositions
        normals: view.currentNormals
      }
      materials: PrincipledMaterial {
        baseColor: view.highlight
        emissiveFactor: Qt.vector3d(0.5, 0.5, 0.5)
        roughness: 0.4
        cullMode: Material.NoCulling
      }
    }

    Model {
      geometry: ProceduralMesh {
        primitiveMode: view.restAsLines ? ProceduralMesh.Lines : ProceduralMesh.Triangles
        positions: view.restPositions
        normals: view.restAsLines ? [] : view.restNormals
      }
      materials: PrincipledMaterial {
        baseColor: view.ghost
        opacity: view.restAsLines ? 0.12 : 0.1
        alphaMode: PrincipledMaterial.Blend
        lighting: PrincipledMaterial.NoLighting
        cullMode: Material.NoCulling
        depthDrawMode: Material.NeverDepthDraw
      }
    }
  }
}
