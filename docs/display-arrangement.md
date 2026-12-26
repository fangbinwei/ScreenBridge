# Display arrangement · 屏幕排列

## Geometry · 坐标与尺寸

The diagram uses millimeters so displays with different scaling factors can share a physical reference line. macOS places displays in whole points. [Arrangement.swift](../Sources/BridgeCore/Arrangement.swift) chooses the closest allowed origin and stores the remaining distance as a calibration offset for the shared edge. A small adjustment can change the offset without moving a display in System Settings.

示意图以毫米为单位，缩放比例不同的屏幕也能共用一条对齐线。macOS 用整数点表示屏幕位置。[排列算法](../Sources/BridgeCore/Arrangement.swift)会选取允许范围内最接近的整数位置，把余量记为两块屏幕之间的校正偏移。微调幅度很小时，系统设置里的屏幕位置可能保持不变。

## Dragging · 拖动

The main display anchors the layout. A neighboring display slides along its shared edge, taking any displays connected through it along for the ride. A move must preserve adjacency. If another path connects the moving group to the main display, the group cannot move independently. The [diagram](../Sources/BridgeCore/CrossingDiagram.swift) and the live pointer use the same routing logic.

主屏固定不动。沿接缝拖动一块屏幕时，依赖它连接到主屏的其他屏幕会一起移动。移动前后要保持相邻关系。如果这组屏幕还通过另一条路径连到主屏，就不能独立拖动。[示意图](../Sources/BridgeCore/CrossingDiagram.swift)和真实指针共用跨屏逻辑。

## Applying and undoing changes · 应用与撤销

The [arrangement transaction](../Sources/BridgeCore/ArrangementTransaction.swift) reads the layout back after a system change. macOS can adjust or reject a request. A new display or a mode change can invalidate a pending edit. Undo restores the previous layout and calibration together. Restore returns to the layout at the start of the current settings session.

[排列事务](../Sources/BridgeCore/ArrangementTransaction.swift)在写入后会重新读取系统排列，因为 macOS 可能会调整或拒绝请求。接入新屏幕或切换显示模式也可能让正在编辑的排列失效。撤销上一步会同时还原排列和校正值。恢复最初排列以本次打开设置时的状态为准。

Run `swift run MappingChecks` to check these cases with simulated displays. 运行 `swift run MappingChecks` 即可用模拟屏幕验证以上行为。
