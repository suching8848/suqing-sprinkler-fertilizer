# 离线工具 | Offline tools

这些工具读取显式提供的游戏、Water Pipes 及 LiveWater 文件，输出到本仓库 `validation/` 或 `releases/`；不会启动游戏客户端、进入世界、安装模组、修改存档或上传工坊。

These tools read explicitly supplied game, Water Pipes and LiveWater files and write only repository validation and release outputs. They do not start the game client, open a world, install a mod, edit saves or upload to Workshop.

## 校验与打包 | Validation and packaging

```sh
python tools/validate_package.py
python tools/build_release.py
```

准备本地创意工坊上传目录（不部署、不上传）：

```sh
python tools/build_workshop.py
```

读取`publishing/workshop.json`、`description.bbcode.txt`、`changenote.txt`、`preview.png`及`mods/`，输出到`releases/Workshop/SuQingSprinklerFertilizer-<version>/`。目录包含`Contents/mods`、512×512且小于1 MB（1,000,000字节）的`preview.png`、`workshop.txt`、`changenote.txt`和逐文件SHA-256清单`manifest.json`。输出目录已存在时直接报错，不删除或覆盖；出现错误后不把残留目录当作可用发布包。

This prepares a local Workshop folder only, with no network calls or installation. Existing output is refused. The source mod and preview are checked byte for byte against the output, and the manifest records their hashes. No saves, enabled lists or personal settings are included.

`workshop.txt` 记录既有工坊 ID `3831881094`，本地候选描述使用 `visibility=private`。发布同包版本时需在工坊页面移除整包的 Water Pipes 必需关系，并按此次正式发布要求核对可见性。Water Pipes `3546314080` 与 LiveWater `3842634322` 的前置分别由对应养护子模组的 `mod.info` 声明。

`workshop.txt` records existing Workshop ID `3831881094` and uses `visibility=private` for the local candidate. When releasing the two-variant package, remove the package-wide Water Pipes requirement on Steam and confirm the intended release visibility. Each variant declares its own prerequisite in `mod.info`.

两种打包方式都会从旧子模组目录读取共用源码、脚本、美术和翻译，并在包内生成完整的 LiveWater 子模组目录。直接复制仓库里的 LiveWater 子目录会缺少共用文件。

Both builders materialize a complete LiveWater directory in the package using shared code, scripts, artwork and translations from the original variant. Use the built package to install the LiveWater variant.

`generate_care_content.py` 会重新生成本仓库的物品、配方、翻译与配方数据，不属于只读检查，修改前先阅读并复核输出；打包不会部署。

`generate_care_content.py` rewrites repository item, recipe, translation and recipe-data files. Review it before regeneration; it is not a read-only check. Packaging never deploys the archive.

## Kahlua 与原生 API | Kahlua and native API checks

需要 Python 3、兼容游戏运行时版本的 JDK，以及自己的合法游戏安装和 Water Pipes。Java 辅助源码由本项目维护，不包含游戏源码；编译输出被 Git 忽略。

Requires Python 3, a JDK compatible with the game's runtime, and your own game/Water Pipes installation. The project-owned Java helpers contain no bundled game source; compiled output is ignored by Git.

```sh
javac -d validation tools/KahluaValidation.java tools/NativeValidation.java
python tools/run_tests.py --game "<game-directory>" --water-pipes "<Waterpipes-version-directory>"
```

要联测 LiveWater 候选，追加 `--live-water` 并传入 LiveWater 1.0.3 实包里包含 `mod.info` 的版本目录。测试在本机游戏 Kahlua 中加载打包后的子模组和 LiveWater 的真实管网代码，使用受控游戏对象覆盖喷水、供料与回收。

Add `--live-water` to test the candidate with the LiveWater 1.0.3 version directory containing `mod.info`. Tests load the staged variant and LiveWater's actual network code in the installed game's Kahlua with controlled game objects for watering, care supply and recovery.

```sh
python tools/run_tests.py --game "<game-directory>" --water-pipes "<Waterpipes-version-directory>" --live-water "<LiveWater-version-directory>"
```

测试使用 Java 的 `KahluaValidation` / `NativeValidation` 入口，不调用游戏启动器。本次 Git 整理期间可使用已存在的本地辅助 class；如未重新编译，应在结果中说明，不能声称完成了 fresh compile。

Tests invoke the Java `KahluaValidation` / `NativeValidation` helpers, not the game launcher. Existing local helper classes may be used during source synchronization; report that limitation instead of claiming a fresh compilation.
