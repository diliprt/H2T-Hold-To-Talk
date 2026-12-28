# Dated logs only: old undated entries cannot be reliably compared by day.
function percentile(group, p,   i,j,t,a,n,rank) {
    n = count[group]
    for (i=1; i<=n; i++) a[i] = totals[group,i]
    for (i=2; i<=n; i++) {
        t=a[i]; j=i-1
        while (j>=1 && a[j]>t) { a[j+1]=a[j]; j-- }
        a[j+1]=t
    }
    rank=int(n*p); if (rank < n*p) rank++
    return a[rank < 1 ? 1 : rank]
}
/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ {
    if (index($0, "launch — H2T ")) {
        build="unknown"
        for (i=1;i<=NF;i++) if ($i=="H2T") { build=$(i+1); break }
        fallback=0
    }
    if (index($0, "refinement fallback —")) fallback=1
    if (!index($0, "latency transcription=")) next
    timestamp=$1 " " $2
    if (timestamp < since) { fallback=0; next }
    delete value
    for (i=1;i<=NF;i++) {
        split($i,pair,"=")
        if (length(pair[2])) value[pair[1]]=pair[2]
    }
    if (value["total"]=="" || value["engine"]=="") { fallback=0; next }
    result=value["result"]
    if (result=="") result=(value["mode"]=="raw" ? "raw" : (fallback ? "fallback" : "unknown"))
    version=value["version"]
    if (version=="") version=(build=="" ? "unknown" : build)
    group=version "/" value["engine"] "/" value["mode"] "/" result
    count[group]++
    totals[group,count[group]]=value["total"]+0
    total[group]+=value["total"]+0
    stt[group]+=value["transcription"]+0
    cleanup[group]+=value["refinement"]+0
    insertion[group]+=value["insertion"]+0
    startup[group]+=value["startup"]+0
    if (!first || timestamp<first) first=timestamp
    if (!last || timestamp>last) last=timestamp
    fallback=0
    samples++
}
END {
    if (!samples) { print "No dated H2T latency samples since " since; exit }
    print "Samples: " samples " | " first " to " last
    print "All times in seconds. Total = release-to-paste-posted, not target-app render time."
    print "Startup = accepted trigger to CLI start command; excludes hold debounce and mic readiness."
    printf "%-43s %4s %7s %8s %8s %8s %8s %8s %8s\n", "version/engine/mode/result", "n", "STTavg", "cleanAvg", "pasteAvg", "startAvg", "totalAvg", "totalP50", "totalP95"
    for (group in count) {
        n=count[group]
        printf "%-43s %4d %7.3f %8.3f %8.3f %8.3f %8.3f %8.3f %8.3f\n", group,n,stt[group]/n,cleanup[group]/n,insertion[group]/n,startup[group]/n,total[group]/n,percentile(group,0.5),percentile(group,0.95)
    }
    print "Fallback means raw text after failed cleanup. Unknown means the older log did not record success explicitly."
    print "Small or unmatched samples are observations, not a controlled speed comparison."
}
