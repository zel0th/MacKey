import AppKit
import ApplicationServices
import Foundation

// Hosted fixture only. Inspect exactly one disposable app and its own window.
// No permission prompts, global input, owner windows or application inventory.
@main struct MainWindowLayoutQA {
    static func get(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success ? value : nil
    }
    static func text(_ e: AXUIElement, _ key: String) -> String {
        get(e,key) as? String ?? ""
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let a=get(e,kAXPositionAttribute),CFGetTypeID(a)==AXValueGetTypeID(),
              let b=get(e,kAXSizeAttribute),CFGetTypeID(b)==AXValueGetTypeID() else{return nil}
        var origin=CGPoint.zero,size=CGSize.zero
        guard AXValueGetValue(a as! AXValue,.cgPoint,&origin),AXValueGetValue(b as! AXValue,.cgSize,&size),
              size.width>0,size.height>0,[origin.x,origin.y,size.width,size.height].allSatisfy(\.isFinite) else{return nil}
        return CGRect(origin:origin,size:size)
    }
    static func render(_ outcome:String,_ details:[String:Any]=[:]) {
        var result=details; result["outcome"]=outcome
        if let data=try? JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]),
           let output=String(data:data,encoding:.utf8){print(output)}
    }
    // Pause only the disposable lesson via its existing accessible footer
    // button. An already-paused fixture is acceptable, but arbitrary
    // keyboard input or interacting with another app is not.
    static func ensurePaused(_ w:AXUIElement,pid:pid_t)->Bool {
        var pending:[AXUIElement]=[w], buttons:[AXUIElement]=[],nodes=0,resumeVisible=false
        let deadline=ProcessInfo.processInfo.systemUptime+4
        while let node=pending.popLast(),nodes<600,ProcessInfo.processInfo.systemUptime<deadline {
            nodes+=1
            AXUIElementSetMessagingTimeout(node,0.12)
            if text(node,kAXRoleAttribute)==kAXButtonRole {
                let description=text(node,kAXDescriptionAttribute),title=text(node,kAXTitleAttribute)
                let help=text(node,kAXHelpAttribute)
                if [description,title].contains("Продолжить тренировку"){resumeVisible=true}
                if [description,title].contains("Пауза") && help.contains("Esc"){buttons.append(node)}
            }
            if let children=get(node,kAXChildrenAttribute) as? [AXUIElement] {
                pending.append(contentsOf:children.prefix(200))
            }
        }
        guard pending.isEmpty else{return false}
        if resumeVisible{return true}
        guard buttons.count==1,let button=buttons.first else{return false}
        var owner:pid_t=0
        guard AXUIElementGetPid(button,&owner) == .success,owner==pid,
              AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else{return false}
        Thread.sleep(forTimeInterval:0.45)
        // The normal scan must now independently find the resume overlay
        // inside the actual window; the successful press alone is not proof.
        return true
    }
    // Exercise the real “Мои тексты” toolbar button and attached editor in
    // the same disposable fixture. Never use global typing or user data.
    static func customTextQA(_ app: AXUIElement, _ window: AXUIElement, pid: pid_t) {
        func nodes(_ root: AXUIElement) -> [AXUIElement] {
            var pending = [root], visited: [AXUIElement] = []
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while let node = pending.popLast(), visited.count < 600, ProcessInfo.processInfo.systemUptime < deadline {
                visited.append(node)
                AXUIElementSetMessagingTimeout(node, 0.12)
                if let children = get(node, kAXChildrenAttribute) as? [AXUIElement] {
                    pending.append(contentsOf: children.prefix(200))
                }
            }
            return pending.isEmpty ? visited : []
        }
        func matches(_ root: AXUIElement, role: String, label: String) -> [AXUIElement] {
            nodes(root).filter { node in
                guard text(node,kAXRoleAttribute) == role else { return false }
                let keys = [kAXDescriptionAttribute,kAXTitleAttribute,kAXHelpAttribute]
                    + (role == kAXStaticTextRole ? [kAXValueAttribute] : [])
                return keys.contains {
                    let value = text(node,$0)
                    return role == kAXButtonRole ? value == label : value.contains(label)
                }
            }
        }
        guard let library=matches(window,role:kAXButtonRole,label:"Мои тексты").first,
              AXUIElementPerformAction(library,kAXPressAction as CFString) == .success else {
            render("inconclusive_custom_text_open"); return
        }
        Thread.sleep(forTimeInterval:0.6)
        func currentEditor() -> AXUIElement? {
            matches(app,role:kAXTextAreaRole,label:"Текст упражнения").first
        }
        func enabled() -> Bool? {
            guard let start=matches(app,role:kAXButtonRole,label:"Начать").first,
                  let value=get(start,kAXEnabledAttribute) as? Bool else {return nil}
            return value
        }
        func message(_ label:String)->Bool { !matches(app,role:kAXStaticTextRole,label:label).isEmpty }
        guard let editor=currentEditor() else {render("fail_custom_text_accessibility_label");return}
        var owner:pid_t=0
        guard AXUIElementGetPid(editor,&owner) == .success,owner==pid else {render("inconclusive_custom_text_wrong_owner");return}
        guard enabled()==false,message("Введите или вставьте текст упражнения") else {render("fail_custom_text_empty_state");return}
        for (contents, expectedEnabled, warning) in [
            ("она", true, ""),
            ("🦄", false, "Нет в раскладке"),
            (String(repeating:"а",count:50_001),false,"Сократите текст до 50 000")
        ] {
            guard let editor=currentEditor(),AXUIElementSetAttributeValue(editor,kAXValueAttribute as CFString,contents as CFTypeRef) == .success else {
                render("inconclusive_custom_text_value_unsettable");return
            }
            Thread.sleep(forTimeInterval:0.45)
            guard enabled()==expectedEnabled, warning.isEmpty || message(warning) else {
                render("fail_custom_text_validation_state",["count":contents.count]);return
            }
        }
        render("pass_custom_text_validation",["cases":4])
    }
    static func main() {
        let args=CommandLine.arguments
        guard args.count==5,let pid=pid_t(args[1]),pid>0,
              args[2].hasPrefix("dev.mackey.MacKey.Preview."),
              let app=NSRunningApplication(processIdentifier:pid),
              app.bundleIdentifier==args[2],!app.isTerminated else{render("inconclusive_wrong_fixture");return}
        guard AXIsProcessTrusted() else{render("inconclusive_ax_not_trusted");return}
        let scenario=args[3],requested=args[4]=="minimum"
        let ax=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax,0.15)
        guard let windows=get(ax,kAXWindowsAttribute) as? [AXUIElement],windows.count==1,let w=windows.first else{
            render("inconclusive_fixture_window_count");return
        }
        AXUIElementSetMessagingTimeout(w,0.15)
        if scenario=="customText" {customTextQA(ax,w,pid:pid);return}
        if requested {
            var size=CGSize(width:960,height:740)
            guard let value=AXValueCreate(.cgSize,&size),
                  AXUIElementSetAttributeValue(w,kAXSizeAttribute as CFString,value) == .success else{
                render("inconclusive_resize_unavailable");return
            }
            // Let SwiftUI complete layout, then confirm the actual minimum
            // size (native titlebar height may be added by Window).
            Thread.sleep(forTimeInterval:0.65)
        }
        guard let windowFrame=frame(w) else{render("inconclusive_window_geometry");return}
        if requested && (windowFrame.width<955 || windowFrame.width>1000 || windowFrame.height<735 || windowFrame.height>800) {
            render("inconclusive_minimum_not_reached",["width":windowFrame.width,"height":windowFrame.height]);return
        }
        if scenario=="paused" && !ensurePaused(w,pid:pid) {
            render("inconclusive_could_not_pause_fixture",["width":windowFrame.width,"height":windowFrame.height]);return
        }
        let base:[String:String]=["speed":"символов / мин","accuracy":"точность","errors":"ошибок","text":"Текст упражнения","footer":"Статистика","newLesson":"Новый урок"]
        var expected=scenario=="shortcuts" ? ["quiz":"Сочетания клавиш macOS","footer":"Статистика","newLesson":"Новый урок"] : base
        if scenario=="standard" || scenario=="paused" || scenario=="maxFont" {
            expected["keyEscape"]="esc · Левый"
            expected["keySpace"]="Пробел"
            expected["fingerLegend"]="Следующий палец"
            expected["plan"]="Следующая тренировка"
            expected["planStart"]="Начать план"
        }
        if scenario=="paused" {
            expected["resumeOverlay"]="Продолжить тренировку"
            expected["pausedLesson"]="Пауза"
        }
        if scenario=="keypad" {expected["keypad"]="Физический цифровой блок"}
        var matches:[String:[CGRect]] = [:],scrollRoles=0,nodes=0
        var pending:[AXUIElement]=[w]
        let deadline=ProcessInfo.processInfo.systemUptime+8
        while let node=pending.popLast(),nodes<600,ProcessInfo.processInfo.systemUptime<deadline {
            nodes+=1
            AXUIElementSetMessagingTimeout(node,0.12)
            let role=text(node,kAXRoleAttribute)
            if role==kAXScrollAreaRole || role==kAXScrollBarRole {scrollRoles+=1}
            let labels=[text(node,kAXDescriptionAttribute),text(node,kAXTitleAttribute),text(node,kAXHelpAttribute)]
            // SwiftUI Text exposes the displayed string as AXValue on this
            // macOS SDK, rather than AXTitle/AXDescription. For heading
            // checks accept that value only on actual static-text leaves.
            let headingKeys:Set<String>=["plan","keypad","quiz"]
            let staticLabels = role == kAXStaticTextRole ? labels + [text(node,kAXValueAttribute)] : []
            for (key,needle) in expected {
                let candidates = headingKeys.contains(key) ? staticLabels : labels
                guard candidates.contains(where:{$0.localizedCaseInsensitiveContains(needle)}) else{continue}
                if key=="resumeOverlay" && role != kAXButtonRole {continue}
                if let rect=frame(node){matches[key,default:[]].append(rect)}
            }
            if let children=get(node,kAXChildrenAttribute) as? [AXUIElement] {
                pending.append(contentsOf:children.prefix(200))
            }
        }
        let info:[String:Any]=["scenario":scenario,"width":windowFrame.width,"height":windowFrame.height,"nodes":nodes,
            "scrollRoles":scrollRoles,"requestedMinimum":requested,
            "found":Array(matches.keys).sorted(),
            "missing":expected.keys.filter{matches[$0]==nil}.sorted()]
        if scrollRoles>0 {render("fail_scroll_area_present",info);return}
        if !pending.isEmpty{render("inconclusive_scan_limit",info);return}
        guard expected.keys.allSatisfy({matches[$0] != nil}) else{render("inconclusive_missing_expected_accessibility_nodes",info);return}
        let inside=windowFrame.insetBy(dx:-2,dy:-2)
        // Every expected item must have at least one visible, positive-size
        // accessibility rectangle fully in the actual native window.
        let outside=expected.keys.filter{key in !(matches[key] ?? []).contains(where:{inside.contains($0)})}.sorted()
        if !outside.isEmpty{var failure=info;failure["outside"]=outside;render("fail_elements_outside_window",failure);return}
        render("pass_no_scroll_all_elements_visible",info)
    }
}
