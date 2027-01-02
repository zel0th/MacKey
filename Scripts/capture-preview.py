#!/usr/bin/env python3
"""Capture actual MacKey native windows in a disposable hosted preview.

No global events, accessibility/screen-recording grants, existing preferences
or practice history. Screenshot availability is reported, not fabricated.
"""
import argparse,json,os,plistlib,shutil,struct,subprocess,sys,tempfile,time,uuid
from pathlib import Path

ROOT=Path(__file__).resolve().parent.parent


def seed(state,appearance,scenario):
    state.mkdir()
    # The app decodes its ordinary SavedState schema. Empty history and
    # original synthetic custom text, no account or previous state.
    prefs={"language":"ru","layoutID":"builtin.ru.mac","mode":"manual","manualLevel":1,
           "capitals":False,"numbers":False,"punctuation":False,"showKeyboard":True,"showKeyHint":True,
           "showFingerHint":True,"sound":False,"wordsPerMinute":False,"shape":"ISO","appearance":appearance,
           "errorPolicy":"retry","wordCount":24,"fontSize":40}
    if scenario=="paused":
        prefs.update(capitals=True)
    elif scenario=="maxFont":
        prefs.update(fontSize=48,capitals=True)
    elif scenario=="keypad":
        prefs.update(fontSize=48,practiceFocus="numeric",numericInput="keypad")
    elif scenario=="shortcuts":
        prefs.update(practiceFocus="shortcuts")
    data={"version":1,"preferences":prefs,"history":[],"levels":{},"customTexts":[]}
    (state/"state.json").write_text(json.dumps(data),encoding="utf-8")


def screenshot(app,helper,folder,destination,appearance,scenario="standard",layout_helper=None,minimum=False):
    name=appearance if layout_helper is None else appearance+"-"+scenario+("-min" if minimum else "-default")
    run=folder/name;run.mkdir()
    bundle=run/"MacKey Fixture.app"
    shutil.copytree(app,bundle,symlinks=True)
    plist=bundle/"Contents/Info.plist"
    identifier="dev.mackey.MacKey.Preview."+uuid.uuid4().hex
    info=plistlib.loads(plist.read_bytes());info["CFBundleIdentifier"]=identifier
    plist.write_bytes(plistlib.dumps(info))
    subprocess.run(["codesign","--force","--deep","--sign","-",str(bundle)],check=True,timeout=45,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    subprocess.run(["codesign","--verify","--deep","--strict",str(bundle)],check=True,timeout=10)
    home=run/"Home";home.mkdir()
    tmp=run/"Tmp";tmp.mkdir()
    state=run/"state";seed(state,appearance,scenario)
    env={**os.environ,"MACKEY_DATA_DIR":str(state),"CFFIXED_USER_HOME":str(home),"TMPDIR":str(tmp)+"/"}
    path=destination/(name+".png")
    process=subprocess.Popen([str(bundle/"Contents/MacOS/MacKey"),"-ApplePersistenceIgnoreState","YES","-NSQuitAlwaysKeepsWindows","NO"],
                            env=env,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
    def window():
        if process.poll() is not None:return ""
        return subprocess.check_output([str(helper),str(process.pid)],text=True,timeout=3).strip()
    try:
        deadline=time.monotonic()+12
        win=""
        while process.poll() is None and time.monotonic()<deadline:
            win=window()
            if win:break
            time.sleep(.25)
        if not win:return {"status":"unavailable","reason":"No visible window for isolated fixture PID"}
        time.sleep(1.0)
        if window()!=win:return {"status":"unavailable","reason":"Fixture window changed before capture"}
        layout_result={}
        if layout_helper is not None:
            measured=subprocess.run([str(layout_helper),str(process.pid),identifier,scenario,"minimum" if minimum else "default"],
                                    text=True,capture_output=True,timeout=55 if scenario=="customText" else 20,check=False)
            try:layout_result=json.loads(measured.stdout)
            except ValueError:layout_result={"outcome":"inconclusive_invalid_layout_report"}
            if process.poll() is not None or window()!=win:
                return {"status":"unavailable","reason":"Fixture window changed during layout test","layout":layout_result}
        cap=subprocess.run(["/usr/sbin/screencapture","-x","-o","-l",win,str(path)],capture_output=True,timeout=10)
        if cap.returncode!=0 or not path.is_file():
            path.unlink(missing_ok=True)
            return {"status":"unavailable","reason":"WindowServer capture not available in hosted environment"}
        with path.open("rb") as f: header=f.read(24)
        if len(header)!=24 or header[:8]!=b"\x89PNG\r\n\x1a\n" or header[12:16]!=b"IHDR":
            path.unlink(missing_ok=True);return {"status":"unavailable","reason":"Invalid PNG"}
        w,h=struct.unpack(">II",header[16:24])
        if w<300 or h<250:
            path.unlink(missing_ok=True);return {"status":"unavailable","reason":"Unexpected capture dimensions"}
        result={"status":"captured","file":path.name,"width_px":w,"height_px":h}
        if layout_helper is not None:result["layout"]=layout_result
        return result
    except (OSError,subprocess.SubprocessError,ValueError):
        path.unlink(missing_ok=True);return {"status":"unavailable","reason":"Fixture or capture tool unavailable"}
    finally:
        # End only the disposable child; no input or control of installed app.
        if process.poll() is None:
            process.terminate()
            try:process.wait(timeout=5)
            except subprocess.TimeoutExpired:process.kill();process.wait()
        subprocess.run(["defaults","delete",identifier],env=env,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=False,timeout=5)


def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument("--app",type=Path,required=True);ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--layout-regression",action="store_true",help="Verify actual window AX geometry on hosted runner")
    ap.add_argument("--custom-text-regression",action="store_true",help="Verify real custom text editor validation on hosted runner")
    args=ap.parse_args()
    if args.layout_regression and args.custom_text_regression:ap.error("Choose one regression group")
    if args.output.exists():ap.error("Output must be new directory")
    if sys.platform!="darwin" or os.environ.get("GITHUB_ACTIONS")!="true":ap.error("Only isolated hosted macOS preview")
    args.output.mkdir(parents=True)
    result={}
    with tempfile.TemporaryDirectory(prefix="mackey-native-capture-") as tmp:
        folder=Path(tmp);helper=folder/"window-id"
        try:
            subprocess.run(["xcrun","swiftc","-parse-as-library",str(ROOT/"Scripts/window-id.swift"),"-o",str(helper)],check=True,timeout=45)
            if args.layout_regression or args.custom_text_regression:
                layout_helper=folder/"main-window-layout-qa"
                subprocess.run(["xcrun","swiftc","-parse-as-library",str(ROOT/"Scripts/main-window-layout-qa.swift"),"-o",str(layout_helper)],check=True,timeout=45)
                cases=([("light","customText",False)] if args.custom_text_regression else [("light","standard",False),("dark","paused",True),("dark","maxFont",True),("dark","keypad",True),("light","shortcuts",True)])
            else:
                layout_helper=None
                cases=[("light","standard",False),("dark","standard",False)]
            for appearance,scenario,minimum in cases:
                name=appearance if layout_helper is None else appearance+"-"+scenario+("-min" if minimum else "-default")
                try:result[name]=screenshot(args.app.resolve(),helper,folder,args.output.resolve(),appearance,scenario,layout_helper,minimum)
                except (OSError,subprocess.SubprocessError,ValueError):result[name]={"status":"unavailable","reason":"Unable to prepare isolated fixture app"}
        except (OSError,subprocess.SubprocessError):
            result={a:{"status":"unavailable","reason":"WindowServer helper unavailable"} for a in ("light","dark")}
    (args.output/"capture-report.json").write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result,indent=2))
    if args.custom_text_regression and (len(result)!=1 or any(row.get("status")!="captured" or row.get("layout",{}).get("outcome")!="pass_custom_text_validation" for row in result.values())):
        sys.exit(1)
    if args.layout_regression and (len(result)!=5 or any(row.get("status")!="captured" or row.get("layout",{}).get("outcome")!="pass_no_scroll_all_elements_visible" for row in result.values())):
        # Preserve evidence in the artifact before CI concludes failure.
        sys.exit(1)


if __name__=="__main__":
    main()
