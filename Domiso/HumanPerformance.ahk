; Pure, seeded performance model. This module never sends keys or moves playback.
; Observe each ORIGINAL score group once; pass actual outcomes to record_result.
; Timing values are milliseconds, tempoIntent/retrySlowdown are rate multipliers.
; record_result outcomes: clean, wrong/miss/other error, recovered, retry, ignored.
; Call retry BEFORE moving the score pointer. Only a later observe moves phrase time.
; Observe attaches an internal phrase reference to metrics for delayed outcomes.
; error_plan noticeGroups=-1 means unnoticed; the runtime should carry on playing.

human_model_set_seed(seed := 1)
{
    global human_performance_model
    human_model_ensure()
    human_performance_model.rng := Mod(Abs(Floor(seed)), 2147483646) + 1
    human_performance_model.seeded := 1
}

human_model_ensure()
{
    global human_performance_model
    if(!IsObject(human_performance_model))
        human_performance_model := {rng:1, seeded:0, scopes:{}, scopeOrder:[], active:0}
}

human_model_random(minimum := 0, maximum := 1)
{
    global human_performance_model
    human_model_ensure()
    human_performance_model.rng := Mod(human_performance_model.rng * 48271, 2147483647)
    return minimum + (maximum - minimum) * human_performance_model.rng / 2147483647.0
}

human_model_clamp(value, minimum, maximum)
{
    return Max(minimum, Min(maximum, value))
}

human_model_value(object, key, fallback := 0)
{
    return IsObject(object) && object.HasKey(key) ? object[key] : fallback
}

human_model_reset(scoreKey, voiceMode, keepMemory := 1)
{
    global human_performance_model
    human_model_ensure()
    human_model_finish_phrase()
    model := human_performance_model
    if(!keepMemory)
        model.scopes := {}, model.scopeOrder := []
    if(!model.seeded)
        model.rng := Mod(A_TickCount + 7919, 2147483646) + 1
    model.scoreKey := scoreKey, model.voiceMode := voiceMode
    model.performanceId := human_model_value(model,"performanceId",0)+1
    model.references := {}, model.referenceOrder := []
    ; One draw per performance, retained when the player switches voice.
    model.traits := {caution:human_model_random(0.75,1.25)
        , awareness:human_model_random(0.35,0.95), resilience:human_model_random(0.65,1.25)
        , rush:human_model_random(-0.65,0.65), handedness:human_model_random(-0.45,0.45)
        , expressiveness:human_model_random(0.6,1.2)}
    model.pressure := 12, model.fatigue := 0, model.confidence := 68
    model.leftLoad := 0, model.rightLoad := 0, model.drift := 0, model.tempoIntent := 1
    model.cleanRun := 0, model.errorRun := 0, model.lastDelay := -1, model.lastContext := ""
    model.active := 1
    human_model_select_scope()
    human_model_new_phrase()
    return model.traits.Clone()
}

human_model_select_scope()
{
    global human_performance_model
    model := human_performance_model
    key := StrLen(model.scoreKey) ":" model.scoreKey "|" model.voiceMode
    if(!model.scopes.HasKey(key))
    {
        while(model.scopeOrder.Length() >= 12)
            model.scopes.Delete(model.scopeOrder.RemoveAt(1))
        model.scopes[key] := {patterns:{}, order:[], phrases:[], uses:0,hotspots:{},hotspotOrder:[]}
        model.scopeOrder.Push(key)
    }
    model.scopeKey := key, model.scope := model.scopes[key]
}

human_model_switch_voice(mode)
{
    global human_performance_model
    human_model_ensure()
    model := human_performance_model
    if(!model.active)
        return human_model_reset("",mode)
    if(model.voiceMode = mode)
        return 1
    human_model_finish_phrase()
    model.voiceMode := mode
    human_model_select_scope()
    human_model_new_phrase()
    model.lastDelay := -1, model.lastContext := "", model.drift := 0
    return 1
}

human_model_new_phrase()
{
    global human_performance_model
    human_performance_model.phrase := {start:-1, lastDelay:-1, signature:"", prefixes:[],closed:0
        , groups:[], clean:0, errors:0, retries:0, recovered:0, familiarity:0}
}

human_model_group(metrics)
{
    beat := Max(1,human_model_value(metrics,"beatMs",500))
    result := {pitches:[],durations:[],voiceMasks:[],offset:0,lead:0,beatMs:beat}
    sorted := []
    for _,note in metrics.group
    {
        if(sorted.Length() >= 24)
            break
        index := sorted.Length()+1
        for position,existing in sorted
            if(note.pitch < existing.pitch)
            {
                index := position
                break
            }
        sorted.InsertAt(index,note)
    }
    for _,note in sorted
    {
        result.pitches.Push(note.pitch+0)
        result.durations.Push(Max(1,human_model_value(note,"time",beat/2)))
        result.voiceMasks.Push(human_model_value(note,"voiceMask",8))
        result.lead := note.pitch+0
    }
    return result
}

human_model_group_token(group, gapBeats)
{
    token := Round(gapBeats*16) ":"
    for index,pitch in group.pitches
        token .= pitch "/" Round(group.durations[index]/group.beatMs*16) "/" group.voiceMasks[index] ","
    return token ";"
}

human_model_hotspot_context(scope, delay, beat)
{
    result := {targetedRepair:0,approachingMistake:0,mistakeStrength:0
        ,mistakeAt:-1,mistakeCaution:0}
    if(!IsObject(scope.hotspots))
        return result
    for _,spot in scope.hotspots
    {
        gap := spot.at-delay
        if(spot.strength<0.15 || gap < -1 || gap>beat)
            continue
        caution := Min(1,spot.strength/3.0)*(1-Max(0,gap)/beat*0.70)
        isTarget := Abs(gap)<=1
        if(!isTarget && caution<=result.mistakeCaution)
            continue
        result.targetedRepair := isTarget
        result.approachingMistake := gap>1
        result.mistakeStrength := spot.strength
        result.mistakeAt := spot.at
        result.mistakeCaution := caution
        if(isTarget)
            return result
    }
    return result
}

human_model_record_hotspot(scope, metrics, outcome)
{
    if(!IsObject(scope))
        return
    if(!IsObject(scope.hotspots))
        scope.hotspots := {}, scope.hotspotOrder := []
    onset := Round(human_model_value(metrics,"baseDelay",0))
    key := "at:" onset
    isError := outcome!="clean" && outcome!="recovered" && outcome!="retry" && outcome!="ignored"
    if(!scope.hotspots.HasKey(key))
    {
        if(!isError)
            return
        while(scope.hotspotOrder.Length()>=128)
            scope.hotspots.Delete(scope.hotspotOrder.RemoveAt(1))
        scope.hotspots[key] := {at:onset,beatMs:Max(1,human_model_value(metrics,"beatMs",500))
            ,strength:0,errors:0,successes:0}
        scope.hotspotOrder.Push(key)
    }
    spot := scope.hotspots[key]
    if(isError)
        spot.errors := Min(100,spot.errors+1), spot.strength := Min(6,spot.strength+1.4)
    else if(outcome="clean" || outcome="recovered")
    {
        spot.successes := Min(100,spot.successes+1)
        spot.strength := Max(0,spot.strength*(outcome="recovered" ? 0.52 : 0.70)-0.08)
    }
    ; A retry and an unnoticed error have not demonstrated successful recovery.
}

human_model_finish_phrase()
{
    global human_performance_model
    model := human_performance_model
    if(!IsObject(model) || !model.active || !IsObject(model.phrase)
    || !IsObject(model.scope) || !model.phrase.groups.Length())
        return
    phrase := model.phrase, scope := model.scope
    scope.uses += 1
    for _,signature in phrase.prefixes
    {
        if(!scope.patterns.HasKey(signature))
        {
            while(scope.order.Length() >= 256)
                scope.patterns.Delete(scope.order.RemoveAt(1))
            scope.patterns[signature] := {visits:0,clean:0,errors:0,retries:0,recovered:0}
            scope.order.Push(signature)
        }
        item := scope.patterns[signature]
        item.visits := Min(100,item.visits+1)
        item.clean := Min(300,item.clean+phrase.clean)
        item.errors := Min(100,item.errors+phrase.errors)
        item.retries := Min(100,item.retries+phrase.retries)
        item.recovered := Min(100,item.recovered+phrase.recovered)
    }
    ; Exact repeated phrases update their existing exemplar; no unbounded log.
    found := 0
    for index,item in scope.phrases
        if(item.signature = phrase.signature)
        {
            scope.phrases.RemoveAt(index)
            found := item
            break
        }
    exemplar := {signature:phrase.signature,groups:phrase.groups
        ,visits:IsObject(found) ? Min(100,found.visits+1) : 1}
    scope.phrases.Push(exemplar)
    if(scope.phrases.Length()>32)
        scope.phrases.RemoveAt(1)
    phrase.closed := 1
    human_model_new_phrase()
}

human_model_observe(metrics, upcomingScore := 0)
{
    global human_performance_model
    human_model_ensure()
    if(!human_performance_model.active)
        human_model_reset("", "full")
    model := human_performance_model
    delay := human_model_value(metrics,"baseDelay",0)
    beat := Max(1,human_model_value(metrics,"beatMs",500))
    group := human_model_group(metrics)
    ; Repeated scheduler checks at one onset must not accumulate pressure/fatigue.
    identity := delay "|" human_model_group_token(group,0)
    if(IsObject(model.lastContext) && identity = model.lastIdentity)
    {
        metrics.humanModelReference := model.lastReference
        return model.lastContext
    }
    phrase := model.phrase
    if(phrase.start>=0 && (delay<phrase.lastDelay || delay-phrase.start>=beat*4
    || (human_model_value(metrics,"restBefore",0)>=beat*0.65 && phrase.groups.Length()>=2)
    || phrase.groups.Length()>=64))
    {
        human_model_finish_phrase()
        phrase := model.phrase
    }
    if(phrase.start<0)
        phrase.start := delay
    gap := phrase.lastDelay<0 ? 0 : Max(0,(delay-phrase.lastDelay)/beat)
    group.offset := delay-phrase.start
    phrase.signature .= human_model_group_token(group,gap)
    phrase.prefixes.Push(phrase.signature)
    phrase.groups.Push(group)
    phrase.lastDelay := delay
    familiarity := 0
    if(model.scope.patterns.HasKey(phrase.signature))
    {
        known := model.scope.patterns[phrase.signature]
        familiarity := human_model_clamp(known.visits*15 + known.clean*1.5 + known.recovered*3,0,100)
    }
    phrase.familiarity := Max(phrase.familiarity,familiarity)
    elapsedBeats := model.lastDelay<0 ? 0.5 : human_model_clamp((delay-model.lastDelay)/beat,0.12,4)
    restBeats := human_model_clamp(human_model_value(metrics,"restBefore",0)/beat,0,8)
    left := 0, right := 0, low := 999, high := -999
    for _,pitch in group.pitches
    {
        if(pitch<60)
            left += 1
        else
            right += 1
        low := Min(low,pitch), high := Max(high,pitch)
    }
    difficulty := human_model_clamp(human_model_value(metrics,"score",0),0,100)
    upcoming := human_model_clamp(upcomingScore,0,100)
    hotspot := human_model_hotspot_context(model.scope,delay,beat)
    decay := Exp(-(elapsedBeats+restBeats*2)/12)
    model.leftLoad := human_model_clamp(model.leftLoad*decay+left*(2.1-model.traits.handedness),0,100)
    model.rightLoad := human_model_clamp(model.rightLoad*decay+right*(2.1+model.traits.handedness),0,100)
    anticipation := Max(0,upcoming-difficulty*0.65) * (1-familiarity/150)
    model.pressure := human_model_clamp(model.pressure+(difficulty-35)*elapsedBeats*0.045
        + anticipation*0.035 - restBeats*4 - familiarity*elapsedBeats*0.008,0,100)
    model.fatigue := human_model_clamp(model.fatigue+elapsedBeats*(0.12+difficulty*0.005)
        - restBeats*0.9,0,100)
    model.confidence := human_model_clamp(72+familiarity*0.23-model.pressure*0.36
        -model.fatigue*0.14-model.errorRun*3,15,95)
    ; Familiarity belongs to an entire pattern; error location belongs to an onset.
    ; Deliberate preparation lowers the chance of repeating that exact mistake.
    risk := human_model_clamp((3+difficulty*0.25+model.pressure*0.24+model.fatigue*0.14
        -familiarity*0.20-hotspot.mistakeCaution*7)/model.traits.caution,2,82)
    phase := human_model_clamp((delay-phrase.start)/beat/4,0,1)
    phraseCurve := Sin(phase*3.141592653589793)*model.traits.rush*0.026
        -Max(0,phase-0.70)*0.12*model.traits.expressiveness
    desiredTempo := 1+phraseCurve-anticipation*0.00055-model.pressure*0.0002+familiarity*0.00012
        -hotspot.mistakeCaution*0.08
    model.tempoIntent := human_model_clamp(model.tempoIntent*0.72+desiredTempo*0.28,0.86,1.055)
    model.drift := human_model_clamp(model.drift*0.78+human_model_random(-5,5)
        +model.traits.rush*1.6, -24,32)
    timing := Round(model.drift+Max(0,phase-0.72)*beat*0.075*model.traits.expressiveness)
    remembered := human_model_remembered_group(metrics)
    mismatch := 0
    if(remembered.HasKey("pitches"))
        mismatch := human_model_group_token(remembered,0) != human_model_group_token(group,0)
    context := {difficulty:difficulty,risk:risk
        ,anticipationMs:Round(human_model_clamp(anticipation*model.traits.caution*0.9
            +hotspot.mistakeCaution*55,0,120))
        ,timingOffset:timing,leftLoad:model.leftLoad,rightLoad:model.rightLoad
        ,phraseId:phrase.signature,phraseStart:phrase.start,familiarity:familiarity,pressure:model.pressure
        ,fatigue:model.fatigue,confidence:model.confidence,tempoIntent:model.tempoIntent
        ,traits:model.traits.Clone(),rememberedGroup:remembered
        ,rememberedPitches:remembered.HasKey("pitches") ? remembered.pitches.Clone() : []
        ,memoryMismatch:mismatch,upcomingDifficulty:upcoming,phrasePhase:phase
        ,targetedRepair:hotspot.targetedRepair,approachingMistake:hotspot.approachingMistake
        ,mistakeStrength:hotspot.mistakeStrength,mistakeAt:hotspot.mistakeAt
        ,mistakeCaution:hotspot.mistakeCaution}
    reference := {identity:identity,scopeKey:model.scopeKey,scope:model.scope,phrase:phrase
        ,performanceId:model.performanceId}
    metrics.humanModelReference := reference
    referenceKey := model.scopeKey "|" identity
    if(!model.references.HasKey(referenceKey))
    {
        while(model.referenceOrder.Length()>=256)
            model.references.Delete(model.referenceOrder.RemoveAt(1))
        model.referenceOrder.Push(referenceKey)
    }
    model.references[referenceKey] := reference
    model.lastReference := reference
    model.lastDelay := delay, model.lastIdentity := identity, model.lastContext := context
    return context
}

human_model_remembered_group(metrics, offsetGroups := 0)
{
    global human_performance_model
    model := human_performance_model
    if(!IsObject(model) || !model.active || !IsObject(model.scope))
        return {}
    index := Max(1,model.phrase.groups.Length()+offsetGroups)
    if(!model.phrase.groups.Length())
        return {}
    first := model.phrase.groups[1]
    ; Match a similar opening and relative rhythm, retaining source pitches/voice.
    best := "", bestCost := 9999
    Loop, % model.scope.phrases.Length()
    {
        candidate := model.scope.phrases[model.scope.phrases.Length()-A_Index+1]
        opening := candidate.groups[1]
        if(index>candidate.groups.Length() || Abs(first.lead-opening.lead)>12
        || Abs(first.pitches.Length()-opening.pitches.Length())>1)
            continue
        cost := Abs(first.lead-opening.lead)*0.35
            +Abs(first.pitches.Length()-opening.pitches.Length())*2
        compared := Min(3,index-1,model.phrase.groups.Length(),candidate.groups.Length())
        Loop, %compared%
        {
            current := model.phrase.groups[A_Index], known := candidate.groups[A_Index]
            cost += Abs((current.lead-first.lead)-(known.lead-opening.lead))*0.7
                +Abs(current.offset/current.beatMs-known.offset/known.beatMs)*2
        }
        if(cost<bestCost && cost<=9)
            best := candidate, bestCost := cost
    }
    if(!IsObject(best))
        return {}
    source := best.groups[index]
    return {pitches:source.pitches.Clone(),durations:source.durations.Clone()
        ,voiceMasks:source.voiceMasks.Clone(),offset:source.offset,lead:source.lead
        ,beatMs:source.beatMs,phraseId:best.signature,similarity:1-bestCost/10}
}

human_model_error_plan(metrics, errorKind := "")
{
    global human_performance_model
    context := human_model_observe(metrics)
    model := human_performance_model
    if(errorKind="")
        errorKind := "wrong"
    beat := Max(1,human_model_value(metrics,"beatMs",500))
    severity := errorKind="phraseConfusion" ? 80 : errorKind="octave" ? 67
        : errorKind="anticipation" ? 58 : errorKind="repeatedKey" ? 38
        : errorKind="miss" ? 32 : 52
    severity := human_model_clamp(severity+context.difficulty*0.16
        +model.errorRun*4-context.familiarity*0.12,10,100)
    awareness := human_model_clamp(model.traits.awareness-context.fatigue*0.002
        +severity*0.002+context.familiarity*0.001,0.15,0.98)
    noticeRoll := human_model_random()
    noticeGroups := noticeRoll<awareness*0.66 ? 0
        : noticeRoll<awareness ? 1 : noticeRoll<0.94 ? 2+Floor(human_model_random(0,3)) : -1
    ; -1 is deliberately unnoticed, not an instruction to pause indefinitely.
    repairRoll := human_model_random(0,100)
    if(noticeGroups<0 || (severity<48 && repairRoll<22/model.traits.caution))
        repair := "ignore"
    else if(errorKind="phraseConfusion" || (severity>=65 && repairRoll>58))
        repair := "phrase"
    else if(noticeGroups>=2 || repairRoll>67)
        repair := "local"
    else
        repair := "correct"
    pauseMs := repair="ignore" ? 0 : Round(beat*(0.10+severity*0.003)
        *human_model_random(0.78,1.35)*model.traits.caution)
    if(repair="phrase")
        pauseMs += Round(beat*human_model_random(0.18,0.55))
    pauseMs := human_model_clamp(pauseMs,0,700)
    handBias := model.leftLoad-model.rightLoad-model.traits.handedness*15
    hand := handBias+human_model_random(-12,12)>0 ? "left" : "right"
    slowdown := human_model_clamp(1-(severity*0.0016+context.pressure*0.0008)
        /model.traits.resilience+context.familiarity*0.0004,0.70,0.98)
    return {noticeGroups:noticeGroups,repair:repair,pauseMs:pauseMs,retrySlowdown:slowdown
        ,hand:hand,otherHandContinues:repair!="phrase" && severity<85
        ,errorKind:errorKind,severity:severity,rememberedGroup:context.rememberedGroup}
}

human_model_record_result(metrics, outcome)
{
    global human_performance_model
    human_model_ensure()
    model := human_performance_model
    identity := human_model_value(metrics,"baseDelay",0) "|" human_model_group_token(human_model_group(metrics),0)
    reference := human_model_value(metrics,"humanModelReference","")
    if(!IsObject(reference) || reference.identity!=identity
    || reference.performanceId!=model.performanceId)
    {
        key := model.scopeKey "|" identity
        if(IsObject(model.references) && model.references.HasKey(key))
            reference := model.references[key]
        else if(!model.active || human_model_value(metrics,"baseDelay",0)>=model.lastDelay)
        {
            human_model_observe(metrics)
            reference := metrics.humanModelReference
        }
        else
            reference := ""
    }
    ; Feedback is about the original phrase, even after the listener has moved on.
    ; An unknown stale event may influence current pressure, but never rewinds time.
    phrase := IsObject(reference) ? reference.phrase : ""
    cleanDelta := 0, errorDelta := 0, retryDelta := 0, recoveredDelta := 0
    if(outcome="clean" || outcome="recovered")
    {
        cleanDelta := 1, model.cleanRun += 1, model.errorRun := Max(0,model.errorRun-1)
        recovery := outcome="recovered" ? 4 : 0.8
        model.pressure := Max(0,model.pressure-recovery*model.traits.resilience)
        if(outcome="recovered")
            recoveredDelta := 1
    }
    else if(outcome="retry")
    {
        retryDelta := 1
        model.pressure := Min(100,model.pressure+3)
    }
    else if(outcome="ignored")
        model.pressure := Min(100,model.pressure+0.5)
    else
    {
        errorDelta := 1, model.errorRun += 1, model.cleanRun := 0
        model.pressure := Min(100,model.pressure+6+Min(8,model.errorRun*1.5))
    }
    if(IsObject(phrase))
    {
        human_model_record_hotspot(reference.scope,metrics,outcome)
        phrase.clean += cleanDelta, phrase.errors += errorDelta
        phrase.retries += retryDelta, phrase.recovered += recoveredDelta
        if(phrase.closed)
            for _,signature in phrase.prefixes
                if(reference.scope.patterns.HasKey(signature))
                {
                    item := reference.scope.patterns[signature]
                    item.clean := Min(300,item.clean+cleanDelta)
                    item.errors := Min(100,item.errors+errorDelta)
                    item.retries := Min(100,item.retries+retryDelta)
                    item.recovered := Min(100,item.recovered+recoveredDelta)
                }
    }
    if(IsObject(model.lastContext))
        model.lastContext.pressure := model.pressure
    return {pressure:model.pressure,fatigue:model.fatigue,errorRun:model.errorRun}
}

human_model_assert(ByRef result, condition, label)
{
    result.checks += 1
    if(!condition)
        result.failures.Push(label), result.ok := 0
}

human_model_self_test()
{
    global human_performance_model
    saved := human_performance_model
    human_performance_model := ""
    result := {ok:1,checks:0,failures:[]}
    human_model_set_seed(42)
    traits := human_model_reset("test-score","melody",0)
    metrics := {group:[{pitch:60,time:200,voiceMask:1}],baseDelay:0,beatMs:500
        ,lead:60,span:0,score:35,twoHand:0,restBefore:0,restAfter:300}
    first := human_model_observe(metrics,85)
    second := human_model_observe(metrics,85)
    human_model_assert(result,first.fatigue=second.fatigue,"repeated observe is idempotent")
    human_model_assert(result,first.anticipationMs>0,"upcoming difficulty has anticipation")
    human_model_record_result(metrics,"clean")
    metrics.baseDelay := 500, metrics.group[1].pitch := 62
    human_model_record_result(metrics,"wrong")
    stressed := human_performance_model.pressure
    human_model_record_result(metrics,"retry")
    metrics.baseDelay := 3000, metrics.group[1].pitch := 60
    repeated := human_model_observe(metrics)
    human_model_assert(result,repeated.familiarity>0,"same phrase recognized at another absolute time")
    human_model_assert(result,repeated.phraseStart=3000,"phrase start returns current occurrence time")
    human_model_assert(result,repeated.rememberedPitches.Length()=1
        && repeated.rememberedPitches[1]=60,"remembered source pitch available")
    metrics.baseDelay := 3500, metrics.group[1].pitch := 64
    confused := human_model_observe(metrics)
    human_model_assert(result,confused.memoryMismatch && confused.rememberedPitches[1]=62
        ,"similar phrase recalls previous corresponding group")
    human_model_switch_voice("bass")
    isolated := human_model_observe(metrics)
    human_model_assert(result,isolated.familiarity=0 && !isolated.rememberedPitches.Length()
        ,"memory isolated by voice")
    human_model_assert(result,human_performance_model.traits.caution=traits.caution
        ,"voice switch preserves performer traits")
    human_model_set_seed(88)
    firstPlan := human_model_error_plan(metrics,"phraseConfusion")
    human_model_set_seed(88)
    samePlan := human_model_error_plan(metrics,"phraseConfusion")
    human_model_assert(result,firstPlan.repair=samePlan.repair
        && firstPlan.noticeGroups=samePlan.noticeGroups && firstPlan.pauseMs=samePlan.pauseMs
        ,"seed reproduces error plan")
    seen := {}
    Loop, 180
    {
        plan := human_model_error_plan(metrics,Mod(A_Index,2) ? "miss" : "phraseConfusion")
        seen[plan.repair] := 1
        if(plan.noticeGroups>0)
            seen.delayed := 1
        human_model_assert(result,plan.pauseMs>=0 && plan.pauseMs<=700
            && plan.retrySlowdown>=0.70 && plan.retrySlowdown<=0.98,"bounded repair plan " A_Index)
    }
    human_model_assert(result,seen.HasKey("ignore") && seen.HasKey("correct")
        && seen.HasKey("local") && seen.HasKey("phrase") && seen.HasKey("delayed")
        ,"all repair choices and delayed awareness reachable")
    human_model_set_seed(42)
    freshTraits := human_model_reset("other-score","melody",1)
    fresh := human_model_observe(metrics)
    human_model_assert(result,fresh.familiarity=0,"memory isolated by score")
    human_model_assert(result,freshTraits.caution=traits.caution,"seed reproduces performer traits")
    Loop, 140
    {
        metrics.baseDelay += 250, metrics.score := 90, metrics.restBefore := 0
        metrics.group := [{pitch:48,time:100,voiceMask:4},{pitch:72,time:100,voiceMask:1}]
        loaded := human_model_observe(metrics,95)
    }
    human_model_assert(result,loaded.fatigue>20 && loaded.leftLoad>0 && loaded.rightLoad>0
        ,"continuous difficult passage builds fatigue and both hand loads")
    beforeRest := loaded.pressure
    metrics.baseDelay += 4000, metrics.restBefore := 4000, metrics.score := 5
    rested := human_model_observe(metrics)
    human_model_assert(result,rested.pressure<beforeRest,"rest reduces accumulated pressure")
    human_model_assert(result,human_performance_model.scope.order.Length()<=256
        && human_performance_model.scope.phrases.Length()<=32,"bounded phrase memory")
    human_model_reset("delayed-feedback","melody",0)
    past := {group:[{pitch:60,time:200,voiceMask:1}],baseDelay:0,beatMs:500
        ,lead:60,span:0,score:40,twoHand:0,restBefore:0,restAfter:300}
    human_model_observe(past)
    current := {group:[{pitch:64,time:200,voiceMask:1}],baseDelay:2500,beatMs:500
        ,lead:64,span:0,score:40,twoHand:0,restBefore:0,restAfter:300}
    human_model_observe(current)
    currentPhrase := human_performance_model.phrase
    oldPhrase := past.humanModelReference.phrase
    oldPattern := past.humanModelReference.scope.patterns[oldPhrase.signature]
    human_model_record_result(past,"recovered")
    human_model_assert(result,human_performance_model.lastDelay=2500
        && human_performance_model.phrase=currentPhrase,"delayed recovery does not rewind current phrase")
    human_model_assert(result,oldPhrase.recovered=1 && oldPattern.recovered=1
        ,"delayed result updates its closed original phrase and memory")
    human_model_record_result(past,"retry")
    human_model_assert(result,human_performance_model.lastDelay=2500
        && human_performance_model.phrase=currentPhrase && oldPattern.retries=1
        ,"retry feedback waits for actual pointer movement")
    human_model_observe(past)
    human_model_assert(result,human_performance_model.lastDelay=0
        && human_performance_model.phrase!=currentPhrase,"actual replay observe recognizes the rewind")
    human_model_reset("practice-hotspot","melody",0)
    mistake := {group:[{pitch:64,time:200,voiceMask:1}],baseDelay:2000,beatMs:500
        ,lead:64,span:0,score:20,twoHand:0,restBefore:0,restAfter:300}
    human_model_observe(mistake)
    human_model_record_result(mistake,"wrong")
    far := {group:[{pitch:60,time:200,voiceMask:1}],baseDelay:1000,beatMs:500
        ,lead:60,span:0,score:20,twoHand:0,restBefore:0,restAfter:300}
    farContext := human_model_observe(far)
    human_model_assert(result,!farContext.targetedRepair && !farContext.approachingMistake
        ,"practice hotspot does not mark the whole phrase")
    near := far.Clone(), near.baseDelay := 1600
    nearContext := human_model_observe(near)
    human_model_assert(result,nearContext.approachingMistake && !nearContext.targetedRepair
        && nearContext.mistakeAt=2000 && nearContext.anticipationMs>0
        ,"one beat before the failed onset prepares a targeted slowdown")
    exact := human_model_observe(mistake)
    human_model_assert(result,exact.targetedRepair && !exact.approachingMistake
        && exact.mistakeCaution>nearContext.mistakeCaution,"only the original failed onset is the repair target")
    strength := exact.mistakeStrength
    after := far.Clone(), after.baseDelay := 2250
    afterContext := human_model_observe(after)
    human_model_record_result(after,"clean")
    human_model_assert(result,!afterContext.targetedRepair && !afterContext.approachingMistake
        && human_performance_model.scope.hotspots["at:2000"].strength=strength
        ,"neighboring clean notes neither inherit nor erase the hotspot")
    human_model_record_result(mistake,"recovered")
    human_model_observe(far)
    repaired := human_model_observe(mistake)
    human_model_assert(result,repaired.mistakeStrength<strength
        && repaired.mistakeCaution<exact.mistakeCaution,"successful correction weakens only the precise hotspot")
    Loop, 8
        human_model_record_result(mistake,"clean")
    human_model_observe(far)
    settled := human_model_observe(mistake)
    human_model_assert(result,!settled.targetedRepair && !settled.approachingMistake
        ,"repeated successful practice retires hotspot caution")
    human_model_switch_voice("bass")
    otherVoice := human_model_observe(mistake)
    human_model_assert(result,!otherVoice.targetedRepair && !otherVoice.approachingMistake
        ,"precise error memory stays isolated by selected voice")
    human_model_assert(result,human_performance_model.scope.hotspotOrder.Length()<=128
        ,"bounded precise error memory")
    human_performance_model := saved
    return result
}
