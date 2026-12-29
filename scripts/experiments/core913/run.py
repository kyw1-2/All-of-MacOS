"""BLD-02, branch-only hosted CI. Do not use on a developer Mac."""
import collections, json, os, pathlib, platform, re, shutil, statistics as stats, subprocess, sys, tempfile, time
from pathlib import Path
if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or os.environ.get("GITHUB_ACTIONS") != "true" or platform.system() != "Darwin":
    sys.exit("requires a disposable hosted macOS runner")
ROOT = Path.cwd()
TMP = Path(os.environ["RUNNER_TEMP"])
OUT = TMP/"core913-results"; OUT.mkdir(exist_ok=True)
PAIR = int(os.environ["PAIR"])
ORDER = ["wmo", "files"] if PAIR % 2 else ["files", "wmo"]
JOBS = subprocess.check_output(["sysctl", "-n", "hw.ncpu"], text=True).strip()
def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, **kw)
def save(name, value):
    (OUT/name).write_text(json.dumps(value, indent=2, sort_keys=True)+"\n")
def env(mode):
    return os.environ | {"AOM_COMPILE_BY_FILE":"1", "AOM_EXPERIMENT_CORE_FILES":str(int(mode=="files"))}
def scratch(mode):
    return TMP/("core913-"+mode)
def swift(mode, *extra):
    return ["swift", "build", "--build-system", "native", "-c", "release", "-j", JOBS, "--scratch-path", str(scratch(mode)), *extra]
def binpath(mode):
    return Path(subprocess.check_output(swift(mode, "--show-bin-path"), env=env(mode), text=True).strip().splitlines()[-1])/"AllOfMacOS"
def compile_mode(mode, cold):
    if cold and scratch(mode).exists(): sys.exit("non-cold SwiftPM scratch!")
    start=time.monotonic()
    markers={}
    errs=collections.deque(maxlen=40)
    print("BEGIN", mode, "cold" if cold else "probe-only increment",flush=True)
    with subprocess.Popen(swift(mode,"--product","AllOfMacOS"), env=env(mode), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", bufsize=1) as p:
        for line in p.stdout:
            line=line.rstrip()
            if "error:" in line.lower() or "warning: unexpected" in line: errs.append(line[:600])
            found=re.match(r'^\[\d+/\d+\] (Compiling|Emitting module|Linking)\s+(\S+)',line)
            if found:
                phase,module=found.groups()
                if module in ('AOMCore','AllOfMacOS','AOMMain'):
                    key=phase+" "+module; stamp=round(time.monotonic()-start,3)
                    if key not in markers:
                        markers[key]={"first":stamp}
                        print(f"{mode}: {key} {stamp}s",flush=True)
                    markers[key]["last"]=stamp
            if line.startswith("Build ") or line.startswith("error:"): print(line[:500],flush=True)
        if p.wait(): raise RuntimeError("\n".join(errs))
    wall=time.monotonic()-start
    binary=binpath(mode)
    if not binary.is_file(): sys.exit("missing full product")
    receipt={"mode":mode,"seconds":round(wall,3),"checkpoints":markers,"size":binary.stat().st_size}
    if cold:
        receipt.update(verify_plan(mode))
        save("cold-"+mode+".json",receipt)
    print("RECEIPT:",json.dumps(receipt,sort_keys=True),flush=True)
    return binary

def verify_plan(mode):
    # Inspect SwiftPM's resolved release driver settings, not just Package.swift.
    matches = list(scratch(mode).glob("*/release/description.json"))
    for p in matches:
        for key,command in json.loads(p.read_text()).get("swiftCommands",{}).items():
            if command.get("moduleName") != "AOMCore" and not re.search(r'(^|\.)AOMCore(\.|$)',key):
                continue
            args=command.get("otherArguments",[])
            switches=[a for a in args if a in ("-wmo","-whole-module-optimization","-no-whole-module-optimization")]
            files=("-no-whole-module-optimization" in switches and switches[-1]=="-no-whole-module-optimization")
            wmo=(("-whole-module-optimization" in switches or "-wmo" in switches) and not files) or (command.get("wholeModuleOptimization") is True and not files)
            if not (files if mode=="files" else wmo) or "-O" not in args or "-Onone" in args:
                raise RuntimeError(f"driver did not select {mode} release: wmo={command.get('wholeModuleOptimization')} {args}")
            return {"driverSwitches":switches,"optLevel":"-O","batches":"-enable-batch-mode" in args,
                    "objectCount":len(command.get("objects",[]))}
    raise RuntimeError("missing exact AOMCore driver arguments in SwiftPM plan")

def patch(file, a, b):
    p=ROOT/file;s=p.read_text()
    if s.count(a)!=1: raise RuntimeError("unexpected instrumentation anchor: "+file)
    p.write_text(s.replace(a,b),encoding="utf-8")
def build():
    md={"pair":PAIR,"order":ORDER,"hw_cores":JOBS,"os":platform.mac_ver()[0],"arch":platform.machine(),
        "xcode":subprocess.check_output(["xcodebuild","-version"],text=True).strip(),"swift":subprocess.check_output(["swift","--version"],text=True).strip(),
        "image":os.environ.get("ImageVersion"),"sha":os.environ["GITHUB_SHA"]}
    print(json.dumps(md),flush=True);save("environment.json",md)
    for m in ORDER: compile_mode(m,True)
def instrument():
    # Timing above was the real app (no preview flags/altered sources). CI now
    # instruments only the app; the AOMCore products and their time are untouched.
    app="AllOfMacOS/App/AllOfMacOSApp.swift"; shell="AllOfMacOS/Views/Shell/MainWindow.swift"
    patch(app, ".task { appDelegate.appState = appState }", ".task { appDelegate.appState = appState; Core913Probe.begin(appState) }")
    patch(shell, "case .files: FilesPage()", "case .files: FilesPage().onAppear { Core913Probe.appeared(.files) }")
    patch(shell, "content: { AudioWorkspaceView() }", "content: { AudioWorkspaceView().onAppear { Core913Probe.appeared(.audio) } }")
    shutil.copyfile(ROOT/"scripts/experiments/core913/probe.swift",ROOT/"AllOfMacOS/App/Core913Probe.swift")
    for m in ORDER:
        binary=compile_mode(m,False)
        # Trust/appearance fixes for the disposable probe only, same as the repo's UI checks.
        run("bash","scripts/record-build-sdk.sh",str(binary))
        dest=TMP/("core913-bin-"+m);dest.mkdir(exist_ok=True);shutil.copyfile(binary,dest/"AllOfMacOS");(dest/"AllOfMacOS").chmod(0o755)

def measure():
    results={"wmo":[],"files":[]}
    for i in range(6):
        for m in ORDER if i%2==0 else list(reversed(ORDER)):
            path=OUT/f'{i}-{m}.json'
            binary=TMP/("core913-bin-"+m)/"AllOfMacOS"
            args=[str(binary),"-NSTreatUnknownArgumentsAsOpen","NO","-NSApplicationCrashOnExceptions","YES","-AOMHasSeenTutorial","YES"]
            en=os.environ|{"XCTestConfigurationFilePath":str(TMP/"nonexistent-test-fixture"),"AOM_BUILD_PROBE_OUT":str(path)}
            en["AOM_BUILD_PROBE_START"]=str(time.monotonic_ns())
            proc=subprocess.run(args,env=en,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=50)
            if proc.returncode!=0 or not path.is_file(): raise RuntimeError(proc.stdout.decode(errors="replace")[-3000:])
            doc=json.loads(path.read_text())
            if sorted(doc["timings"])!=sorted(["startup-ms","ui-Files-ms","ui-Audio-ms","audio-ns/frame"]): raise ValueError(doc)
            results[m].append(doc)
            print("RUNTIME",i,m,json.dumps(doc),flush=True)
    checks = {doc["checksum"] for arm in results.values() for doc in arm}
    if len(checks)!=1: raise ValueError("different synthetic audio output")
    # One warmup launch each; five measured launches per mode, alternating order.
    summary={m:{k:stats.median(x["timings"][k] for x in results[m][1:]) for k in results[m][1]["timings"]} for m in ORDER}
    save("runtime-medians.json",summary);print("MEDIANS",json.dumps(summary))

{"build":build,"instrument":instrument,"measure":measure}[sys.argv[1]]()
