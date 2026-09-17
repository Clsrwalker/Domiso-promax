#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
global failures:=0,checks:=0,clockMs:=1000,plans:=[],packets:=[]
global f4_memory,ensemble_model_started:=1,ensemble_model_ready:=1
global ensemble_follow_active:=1,ensemble_io_focus_ok:=1,ensemble_follow_pending:=[]
f4_memory_init()
check(f4_memory.enabled && f4_memory.sync,"two independent defaults on")
check(InStr(f4_memory_cli_flags(),"--heard-memory """) && InStr(f4_memory.path,"heard-melodies.sqlite3"),"quoted absolute CLI path")
setup()
check(packets.Length()=1,"focus change sends control immediately")
check(RegExMatch(packets[1],"^MEMORY_CTL\|\d+\|1\|1\|1\|1000(?:\.0+)?$"),"control includes epoch/focus/flags/QPC sent timestamp")
check(!f4_memory_send_control(1074),"heartbeat does not exceed intended rate")
check(f4_memory_send_control(1075),"75ms heartbeat")
check(ready(),"current epoch MEMORY accepted")
check(f4_memory.canSync && f4_memory.storedPhrases=8,"snapshot state published")
f4_memory_accept_event(10,1100,9,1120)
check(forecast(),"forecast for accepted anchor may await follow decision")
check(!f4_memory_schedule(1390) && !plans.Length(),"unusable queued anchor cannot schedule")
f4_memory_anchor(10,1100,9,1120)
check(!f4_memory_schedule(1389),"not before due time")
check(f4_memory_schedule(1390) && plans.Length()=1,"one scheduled output at due time")
check(plans[1].modelSequence=-1000001 && plans[1].noteIndices[1]=12,"negative PLAY association uses actual output path")
check(!f4_memory_schedule(1391) && plans.Length()=1,"forecast emits once")
item:=event(1480)
check(f4_memory_event_decision(item,12,1500)="pass","stage zero attempted key never hides a real EVENT")

setup_ready()
forecast(),f4_memory_schedule(1390)
check(render(1),"strong waveform probe attaches to correct prediction")
item:=event(1480)
check(f4_memory_event_decision(item,12,1500)="wait","stage one permits short wait")
firstDeadline:=item.memoryWaitUntilMs
check(f4_memory_event_decision(item,12,1520)="wait" && item.memoryWaitUntilMs=firstDeadline,"probe wait never extends")
check(f4_memory_event_decision(item,12,1530)="pass","failed probe releases real event after at most30ms")

setup_ready()
forecast(),f4_memory_schedule(1390)
render(1)
item:=event(1480)
f4_memory_event_decision(item,12,1500)
check(render(2),"full waveform confirmation upgrades probe")
check(f4_memory_event_decision(item,12,1510)="confirmed","full render + narrow matching slot prevents duplicate output")
check(f4_memory_event_decision(item,12,1511)="pass","one proof cannot consume another event")

setup_ready()
forecast(),f4_memory_schedule(1390)
check(f4_memory_receive(wire("CANCEL","1|changed"),1400),"cancel after output accepted")
check(f4_memory.ledger.Length()=1,"cancel preserves sent ledger")
render(2)
item:=event(1480)
check(f4_memory_event_decision(item,12,1510)="confirmed","same-batch cancel cannot erase duplicate protection")

for _,gap in [60,75,90,120]
{
    setup_ready()
    forecast(),f4_memory_schedule(1390),render(2)
    item:=event(1480+gap)
    check(f4_memory_event_decision(item,12,1500+gap)="pass","legitimate same-note repeat " gap "ms remains audible")
}
setup_ready()
forecast(),f4_memory_schedule(1390),render(2)
item:=event(1480)
check(f4_memory_event_decision(item,5,1500)="pass","different pitch never swallowed by matching time")

setup_ready()
forecast(),f4_memory_schedule(1390)
f4_memory_accept_event(11,1400,5,1420),f4_memory_anchor(11,1400,5,1420)
check(f4_memory_receive(wire("FORECAST","2|11|5|1620|1510|1610|950|5|phrase-1|120"),1420),"next forecast can be received")
check(!f4_memory_schedule(1510) && plans.Length()=1,"no unconfirmed prediction chain")
check(!f4_memory_receive(wire("RENDER","1|2|5|1390|1480|1500"),1500),"wrong render pitch rejected")
check(!f4_memory_receive(wire("RENDER","1|2|12|1380|1480|1500"),1500),"wrong sent timestamp rejected")
check(!f4_memory_receive(wire("RENDER","99|2|12|1390|1480|1500"),1500),"wrong prediction id rejected")
check(!f4_memory_receive(wire("RENDER","1|0|12|1390|1480|1500"),1500),"stage zero is not evidence")
check(!f4_memory_receive(wire("RENDER","1|2|12|1390|1480|1621"),1500),"unbounded future proof expiry rejected")

setup_ready()
forecast(),f4_memory_schedule(1390),render(2)
check(f4_memory_receive(wire("CANCEL","0|gap"),1500) && !f4_memory.ledger.Length() && !f4_memory.canSync,"audio gap invalidates render ledger")
setup_ready()
forecast(),f4_memory_schedule(1390),render(2)
check(f4_memory_receive(wire("CANCEL","0|controls"),1500) && !f4_memory.ledger.Length(),"expired control context invalidates ledger")
setup_ready()
forecast(),f4_memory_schedule(1390),render(2)
item:=event(1480)
check(f4_memory_event_decision(item,12,1621)="pass","expired complete proof cannot suppress a delayed live event")

setup_ready()
forecast(),f4_memory_schedule(1390)
f4_memory_receive(wire("FORECAST","2|10|12|1900|1790|1802|950|5|phrase-1|120"),1500)
check(!f4_memory_schedule(1790) && plans.Length()=1,"ledger expiry cannot authorize another prediction from same anchor")
setup_ready()
check(f4_memory_receive(wire("FORECAST","1|10|12|1500|1390|1402|950|5|phrase-1|120"),1120),"strict12ms expiry accepted")
check(!f4_memory_schedule(1403) && !plans.Length(),"13ms late prediction is never emitted")

setup_ready()
check(!f4_memory_receive(wire("FORECAST","1|99|12|1500|1390|1490|950|5|phrase-1|120"),1120),"unknown anchor rejected")
check(!f4_memory_receive(wire("FORECAST","1|10|12|1500|1390|1490|950|5|phrase-1|120"),1491),"already expired forecast rejected")
check(!f4_memory_receive(wire("FORECAST","1|10|12|NaN|1390|1490|950|5|phrase-1|120"),1120),"nonfinite clock rejected")
check(forecast(),"valid forecast accepted after invalid packets")
check(!forecast(),"duplicate forecast id rejected")
check(!f4_memory_schedule(1491) && !IsObject(f4_memory.forecast),"overdue forecast never catches up")

setup_ready()
forecast()
oldEpoch:=f4_memory.epoch
f4_memory_focus(0,1200)
check(f4_memory.epoch=oldEpoch+1 && !IsObject(f4_memory.forecast) && !f4_memory.ledger.Length(),"focus loss advances epoch and clears all pending output")
check(!f4_memory_receive(["DML1","test","MEMORY",oldEpoch,1,"locked",8,"x",8,950,5,12,1500,120,1,110,"ready"],1200),"old epoch cannot rearm")
f4_memory_focus(1,1250)
check(!f4_memory.canSync && !f4_memory_schedule(1400),"focus recovery requires fresh live alignment")
oldEpoch:=f4_memory.epoch
f4_memory_stop(1500)
check(!f4_memory.active && f4_memory.epoch=oldEpoch+1 && InStr(packets[packets.Length()],"|0|1|1|1500"),"stop sends timestamped inactive control")

; Drive the actual EVENT receiver and follow decision, not a second model.
for _,proof in [0,1,2]
{
    setup_ready()
    ensemble_follow_init()
    ensemble_model_reset_session_metrics()
    ensemble_follow_active:=1,ensemble_io_focus_ok:=1
    forecast(),f4_memory_schedule(1390)
    if(proof)
        render(proof)
    clockMs:=1500
    received:=ensemble_model_receive_event(StrSplit("DML1|test|EVENT|11|1500|0|4096|12|910|950|734","|"),clockMs)
    check(received && ensemble_follow_pending.Length()=1,"production receiver accepts real EVENT with proof" proof)
    ensemble_follow_analyze(clockMs)
    if(proof=1)
    {
        check(plans.Length()=1 && ensemble_follow_pending.Length()=1,"production follow holds one original event for acoustic probe")
        clockMs:=1530
        ensemble_follow_analyze(clockMs)
    }
    check(plans.Length()=(proof=2 ? 1 : 2),"production follow emits real event unless full matching render proof" proof)
    check(!ensemble_follow_pending.Length() && f4_memory.anchors.HasKey(11),"heard event remains a usable anchor after dedup" proof)
}
check(f4_memory_action("f4MemorySync","0"),"sync preference can be disabled independently")
check(f4_memory.enabled && !f4_memory.sync,"sync off preserves recording preference")
IniRead, storedSync, setting.ini, f4, heardSync, -1
check(storedSync=0,"sync preference saves only isolated settings")
check(f4_memory_action("f4MemoryEnabled","0") && !f4_memory.enabled,"recording preference persists independently")
check(!f4_memory_action("f4MemoryEnabled","garbage"),"invalid preference is rejected")
FileAppend, % (failures ? "FAIL: " : "PASS: ") "F4 memory protocol and scheduler " checks " assertions`, " failures " failures`n", *
ExitApp, % failures ? 2 : 0

check(ok,name)
{
    global checks,failures
    checks++
    if(!ok)
    {
        failures++
        FileAppend, % "FAIL " name "`n", *
    }
}
setup()
{
    global f4_memory,clockMs,plans,packets,ensemble_io_focus_ok,ensemble_follow_active,ensemble_model_ready
    f4_memory.enabled:=1,f4_memory.sync:=1
    clockMs:=1000,plans:=[],packets:=[],ensemble_io_focus_ok:=1,ensemble_follow_active:=1,ensemble_model_ready:=1
    f4_memory_start(clockMs)
    f4_memory_focus(1,clockMs)
}
setup_ready()
{
    setup()
    ready()
    f4_memory_accept_event(10,1100,9,1120)
    f4_memory_anchor(10,1100,9,1120)
}
wire(kind,fields)
{
    global f4_memory
    return StrSplit("DML1|test|" kind "|" f4_memory.epoch "|" fields,"|")
}
ready()
{
    return f4_memory_receive(wire("MEMORY","1|locked|8|phrase-1|12|950|5|12|1500|120|1|110|ready"),1120)
}
forecast()
{
    return f4_memory_receive(wire("FORECAST","1|10|12|1500|1390|1490|950|5|phrase-1|120"),1120)
}
render(stage)
{
    return f4_memory_receive(wire("RENDER","1|" stage "|12|1390|1480|" (stage=1 ? 1530 : 1620)),1500)
}
event(onset)
{
    return {modelEvent:1,onsetMs:onset,expiresMs:onset+140,dueMs:onset}
}
ensemble_clock_now_ms()
{
    global clockMs
    return clockMs
}
ensemble_live_io_emit(plan,nowMs)
{
    global plans
    plans.Push(plan)
    f4_memory_output_sent(plan.modelSequence,plan.noteIndices[1],nowMs)
    return 1
}
f4_memory_send(message)
{
    global packets
    packets.Push(message)
    return 1
}
f4_calibration_user_root()
{
    return A_WorkingDir "\f4"
}
f4_calibration_absolute_path(path)
{
    return RegExMatch(path,"i)^[A-Z]:\\")>0
}
log_write(args*)
{
}
ensemble_live_extract_energies(args*)
{
    return ""
}
ensemble_timbre_match(args*)
{
    return ""
}
; __MEMORY_FUNCTIONS__
