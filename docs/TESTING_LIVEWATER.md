# LiveWater 单人验收 · 1.1.0-rc.1

适用 Project Zomboid 42.22.2、LiveWater 1.0.3。用独立新档启用 `batman_LiveWater` 和 `SuQingSprinklerFertilizerLiveWater`。新档里的 Water Pipes、原养护子模组和 LiveWire × Waterpipes 水路桥接保持停用。候选包里的 LiveWater 版已包含共用的药肥、配方和界面资源。需要安装前置时使用正版 LiveWater 1.0.3。

## 调试物品清单

在调试模式的 **物品列表** 里按以下名称或 ID 搜索。水泵放在 LiveWater 可识别的取水点旁，按上游方式供电。作物育到能施肥的生长阶段，再设置需要测试的病害。

| 游戏内名称 | 完整物品 ID | 测试数量 |
| --- | --- | --- |
| 水泵 | `Base.Mov_LiveWater_PondPump` | 1 台测基础，2 台测多泵 |
| 水管 | `Base.Mov_LiveWater_Pipe` | 8 段起，按地形增加 |
| 截止阀 | `Base.Mov_LiveWater_Valve` | 1 |
| 喷灌器 | `Base.Mov_LiveWater_Sprinkler` | 1 |
| 自动喷灌器 | `Base.Mov_LiveWater_SprinklerAuto` | 1 |
| 滴灌带 | `Base.Mov_LiveWater_DripLine` | 1 |
| 袋装化肥 | `Base.Fertilizer` | 2 |
| 霉菌喷雾 | `Base.GardeningSprayMilk` | 2 |
| 除虫喷雾 | `Base.GardeningSprayCigarettes` | 2 |
| 蚜虫喷雾 | `Base.GardeningSprayAphids` | 2 |
| 蛞蝓驱虫剂 | `Base.SlugRepellent` | 2 |
| 空园艺喷壶 | `Base.GardeningSprayEmpty` | 3 |
| 空药剂包（50份容量） | `SQSF.EmptyPack50` | 5 |

## 进档检查

1. 右键水泵和两种喷头，确认每台设备各有一个养护菜单。默认容量为每类水泵 1,000 份和喷头 200 份。分别用泵供和喷头本地库存测试五类养护，确认只扣发生效果的项目。
2. 记录普通喷头与自动喷头各自的开阀、出水、株上效果与库存差额。检查同层 5×5 默认范围的角格和范围外对照。已有足够水分的病株，在喷头实际收到水时仍可治疗。
3. 让两个喷头覆盖同一病株，并在同一游戏内十分钟窗口内重复开阀。记录病株与库存，保存重进再重复，确认每株每类只计一次。下一窗口继续喷洒时，仍有病害的作物可以继续处理。排队中的施肥、治虫作物等原动作结束后再参加养护。
4. 在截止阀两侧各放一台泵并存入药肥。关闭阀门后，喷头只能使用可达且本轮实际供水的水泵。泵库存不足或该项泵供关闭时，确认会使用已启用的本地库存。再分别断管、断电和停水，核对库存。滴灌带有水时仅执行上游浇水。
5. 从水泵的管网页分项切换已连通的喷头。离开区域后返回并核对库存。拆除设备并原地重放，从任一当前水泵或喷头的 **拆除余料回收** 页领取旧库存，确认新设备从空库存开始，旧库存只领一次。
6. 分别用原版电网／发电机和 LiveWire 供电检查两种喷头。如果启用 `batman_LiveWaterViewpoint`，再核对设备的第一人称模型。

确认日志出现 `[SQSF LiveWater] 1.1.0-rc.1 ready (single player)`。记录各项出水、用料和作物前后状态。工坊候选准备完成后仍需用上述步骤完成游戏内验收。
