"""Run headless package checks with game Kahlua and controlled Java API fixtures."""
from pathlib import Path
import argparse, hashlib, json, subprocess, re
from package_sources import read_package

parser = argparse.ArgumentParser()
parser.add_argument('--game', type=Path, required=True)
parser.add_argument('--water-pipes', type=Path, required=True)
parser.add_argument('--live-water', type=Path, help='LiveWater version directory containing mod.info and media/')
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
game = args.game.resolve()
out = root/'validation'; out.mkdir(exist_ok=True)
lua = root/'mods/SuQingSprinklerFertilizer/42/media/lua'
wp = args.water_pipes.resolve()
files = sorted(lua.rglob('*.lua'))
# Generate ASCII-safe Lua literals, retaining UTF-8 source bytes for compilation.
def literal(text):
    return '"'+''.join(chr(b) if 32 <= b <= 126 and b not in (34,92) else '\\%03d'%b for b in text.encode('utf-8'))+'"'

def syntax(sources):
    return '\n'.join('assert(loadstring('+literal(source)+','+literal(name)+'))' for name, source in sources)

compile_script = syntax((p.name, p.read_text(encoding='utf-8')) for p in files)
# Exercise real source-reader compatibility checks with currently installed input.
reader = ['local sources = {}']
for name in ['media/lua/server/WPServer.lua','media/lua/shared/WPIso.lua']:
    lines = (wp/name).read_text(encoding='utf-8-sig').splitlines()
    reader.append('sources['+literal(name)+']={'+','.join(map(literal,lines))+'}')
reader.append('function getModFileReader(mod,path) local lines=sources[path]; if not lines then return end; local i=0; return {readLine=function()i=i+1;return lines[i]end,close=function()end} end')
(out/'syntax.lua').write_text(compile_script,encoding='utf-8')
(out/'reader.lua').write_text('\n'.join(reader),encoding='utf-8')
inputs = [out/'syntax.lua', root/'tests/prelude_v3.lua', game/'media/lua/shared/ISBaseObject.lua',
          game/'media/lua/server/Map/SGlobalObject.lua', game/'media/lua/server/Farming/SPlantGlobalObject.lua',
          out/'reader.lua', lua/'shared/SQSF/Resources.lua', lua/'shared/SQSF/Care.lua',
          lua/'shared/SQSF/Network.lua', lua/'shared/SQSF/Core.lua', root/'tests/resources_v3.lua', root/'tests/network_v3.lua',
          game/'media/lua/shared/TimedActions/ISBaseTimedAction.lua', root/'tests/ui_fixture_v3.lua', game/'media/lua/client/ISUI/ISComboBox.lua', lua/'client/SQSF/DeviceView.lua', lua/'client/SQSF/Client.lua', lua/'client/SQSF/ManagementWindow.lua', root/'tests/ui_v4.lua',root/'tests/controls_v5.lua',
          wp/'media/lua/shared/WPUtils.lua',wp/'media/lua/server/WPServer.lua',root/'tests/upstream_v3.lua']
classpath = str(game/'projectzomboid.jar')+';'+str(out)
def kahlua(paths):
    cmd=[str(game/'jre64/bin/java.exe'),'-cp',classpath,'KahluaValidation',*map(str,paths)]
    return subprocess.run(cmd,cwd=game,capture_output=True,text=True,encoding='utf-8',errors='replace')

def live_water_files(live_water):
    """Load checked upstream and staged child modules by their Lua module paths."""
    if not (live_water/'mod.info').is_file():
        parser.error('--live-water must point to the versioned directory containing mod.info')
    module_sources = []
    upstream_sources = {}
    for scope in ('shared', 'server'):
        upstream_lua = live_water/'media/lua'/scope
        for path in sorted(upstream_lua.rglob('*.lua')):
            source = path.read_text(encoding='utf-8-sig')
            upstream_sources[path.relative_to(live_water).as_posix()] = source
            module = path.relative_to(upstream_lua).with_suffix('').as_posix()
            module_sources.append((module, source))
    if not upstream_sources:
        parser.error('--live-water has no shared/server Lua files')
    _, _, package = read_package()
    child_prefix = 'SuQingSprinklerFertilizerLiveWater/42/media/lua/'
    child_files = {
        path[len(child_prefix):]: content
        for path, content in package.items()
        if path.startswith(child_prefix) and path.endswith('.lua')
    }
    if not child_files:
        raise RuntimeError('Built package has no LiveWater child Lua')
    child_sources = {path: content.decode('utf-8-sig') for path, content in child_files.items()}
    compiled = out/'livewater-syntax.lua'
    compiled.write_text(syntax(child_sources.items()), encoding='utf-8')
    for path, source in child_sources.items():
        module_sources.append((path.split('/', 1)[1].removesuffix('.lua'), source))
    index = ['liveWaterModules = {}', 'liveWaterSources = {}']
    for module, source in module_sources:
        index.append(f'liveWaterModules[{literal(module)}]={literal(source)}')
    for path, source in upstream_sources.items():
        lines = ','.join(map(literal, source.splitlines()))
        index.append(f'liveWaterSources[{literal(path)}]={{{lines}}}')
    index.append('liveWaterSources["mod.info"]={' + ','.join(
        map(literal, (live_water/'mod.info').read_text(encoding='utf-8-sig').splitlines())) + '}')
    loader = out/'livewater-modules.lua'
    loader.write_text('\n'.join(index), encoding='utf-8')
    return compiled, loader, child_files

result=kahlua(inputs)
native_cmd=[str(game/'jre64/bin/java.exe'),'--enable-native-access=ALL-UNNAMED','-cp',str(game/'projectzomboid.jar')+';'+str(out),
            'NativeValidation',str(lua.parent/'sandbox-options.txt'),str(lua.parent/'scripts/SQSF_Items.txt'),str(lua.parent/'scripts/SQSF_Recipes.txt')]
native=subprocess.run(native_cmd,cwd=game,capture_output=True,text=True,encoding='utf-8',errors='replace')
text=result.stdout+result.stderr+native.stdout+native.stderr
match=re.search(r'upstream_v3.lua: \[true, (\d+)',text)
native_match=re.search(r'Native validation passed: (\d+) checks',text)
report={'passed':result.returncode==0 and bool(match) and native.returncode==0,
        'assertions':int(match[1]) if match else 0,'native_checks':int(native_match[1]) if native_match else 0,
        'runtime':'installed game Kahlua; real SPlantGlobalObject with controlled Java fixtures',
        'gameplay_verified':False,'source_hashes':{str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in files}}
if args.live_water:
    compiled, loader, child_files = live_water_files(args.live_water.resolve())
    live_inputs = [compiled, root/'tests/prelude_v3.lua', game/'media/lua/shared/ISBaseObject.lua',
                   game/'media/lua/server/Map/SGlobalObject.lua', game/'media/lua/server/Farming/SPlantGlobalObject.lua',
                   game/'media/lua/shared/TimedActions/ISBaseTimedAction.lua', root/'tests/ui_fixture_v3.lua',
                   game/'media/lua/client/ISUI/ISComboBox.lua',
                   loader, root/'tests/livewater.lua']
    live_check = kahlua(live_inputs)
    live_text = live_check.stdout + live_check.stderr
    live_match = re.search(r'livewater.lua: \[true, (\d+)', live_text)
    report['live_water'] = {
        'passed': live_check.returncode == 0 and bool(live_match),
        'assertions': int(live_match[1]) if live_match else 0,
        'compiled_lua': len(child_files),
        'source_hashes': {path: hashlib.sha256(content).hexdigest() for path, content in child_files.items()},
    }
    report['passed'] = report['passed'] and report['live_water']['passed']
    text += live_text
(out/'test-output.txt').write_text(text,encoding='utf-8')
(out/'test-result.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
print(text);print(json.dumps(report,ensure_ascii=False))
raise SystemExit(0 if report['passed'] else 1)
