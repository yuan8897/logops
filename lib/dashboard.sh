#!/usr/bin/env bash
# Source-only renderer; optional provenance is supplied by the caller.
# Browser interactions are inline; no online assets or build tools are required.
render_dashboard() {
    LC_ALL=C awk -v source_label="${LOGOPS_DATA_LABEL:-}" '
    function escape(s) {
        gsub(/&/,"\\&amp;",s); gsub(/</,"\\&lt;",s); gsub(/>/,"\\&gt;",s)
        gsub(/"/,"\\&quot;",s); return s
    }
    function number(v, s,out) {
        s=sprintf("%.0f",v); out=""
        while(length(s)>3) {out="," substr(s,length(s)-2) out;s=substr(s,1,length(s)-3)}
        return s out
    }
    function percent(v,base) {return base ? sprintf("%.1f%%",100*v/base) : "—"}
    function csv(line,f, i,n,c,q,closed) {
        n=1;q=0;closed=0;f[n]=""
        for(i=1;i<=length(line);i++) {
            c=substr(line,i,1)
            if(q) {
                if(c=="\"") {
                    if(substr(line,i+1,1)=="\"") {f[n]=f[n] "\"";i++}
                    else {q=0;closed=1}
                } else f[n]=f[n] c
            } else if(c==",") {n++;f[n]="";closed=0}
            else if(closed) return -1
            else if(c=="\"") {if(f[n]!="") return -1;q=1}
            else f[n]=f[n] c
        }
        return q ? -1 : n
    }
    function fail(message) {print "CSV面板: " message > "/dev/stderr";invalid=1;exit 1}
    function zone_label(zone) {return "UTC" substr(zone,1,3) ":" substr(zone,4,2)}
    function hour_label(key) {return substr(key,1,10) " " substr(key,12,5) " " zone_label(substr(key,20))}
    # Gregorian day number avoids GNU awk-specific time functions.
    function hour_number(key, y,m,d,a) {
        y=substr(key,1,4)+0;m=substr(key,6,2)+0;d=substr(key,9,2)+0
        a=int((14-m)/12);y=y+4800-a;m=m+12*a-3
        return (d+int((153*m+2)/5)+365*y+int(y/4)-int(y/100)+int(y/400)-32045)*24+substr(key,12,2)
    }
    function status_class(code) {
        return substr(code,1,1)=="2" ? "ok" : (substr(code,1,1)=="4" ? "warning" : (substr(code,1,1)=="5" ? "error" : "redirect"))
    }
    function status_name(code) {
        if(substr(code,1,1)=="1") return "信息响应"
        if(code==200) return "请求成功";if(code==201) return "已创建";if(code==204) return "无返回内容"
        if(code==301) return "永久重定向";if(code==302) return "临时重定向";if(code==304) return "使用缓存"
        if(code==400) return "请求错误";if(code==401) return "需要认证";if(code==403) return "禁止访问"
        if(code==404) return "资源不存在";if(code==408) return "请求超时";if(code==429) return "请求过多"
        if(code==500) return "服务内部错误";if(code==502) return "网关错误";if(code==503) return "服务暂不可用"
        if(code==504) return "网关超时"
        return substr(code,1,1)=="2" ? "成功响应" : (substr(code,1,1)=="3" ? "重定向" : (substr(code,1,1)=="4" ? "客户端错误" : "服务端错误"))
    }
    function status_ring( i,value,offset,classes,labels) {
        if(!total) return
        split("2 3 4 5 1",classes," ")
        labels[2]="成功响应";labels[3]="重定向";labels[4]="客户端错误";labels[5]="服务端错误";labels[1]="信息响应"
        print "<div class=\"status-overview\"><svg class=\"status-donut\" viewBox=\"0 0 128 128\" role=\"img\" aria-label=\"HTTP 响应类别占比，具体数值见旁边图例\"><circle class=\"ring-bg\" cx=\"64\" cy=\"64\" r=\"47\"/>"
        offset=0
        for(i=1;i<=5;i++) {
            value=status_totals[classes[i]]/total*100
            if(value>0) printf "<circle class=\"ring-part ring-%s\" data-status=\"%s\" cx=\"64\" cy=\"64\" r=\"47\" pathLength=\"100\" stroke-dasharray=\"%.4f %.4f\" stroke-dashoffset=\"%.4f\" transform=\"rotate(-90 64 64)\"><title>%s：%s</title></circle>\n",classes[i],classes[i],value,100-value,-offset,labels[classes[i]],percent(status_totals[classes[i]],total)
            offset+=value
        }
        printf "<text class=\"ring-total\" x=\"64\" y=\"64\" text-anchor=\"middle\">%s</text><text class=\"ring-caption\" x=\"64\" y=\"81\" text-anchor=\"middle\">总请求</text></svg><div class=\"status-legend\">\n",number(total)
        for(i=1;i<=5;i++) if(status_totals[classes[i]]) printf "<button type=\"button\" class=\"legend-row\" data-status=\"%s\" aria-pressed=\"false\"><span class=\"legend-name\"><i class=\"legend-dot dot-%s\" aria-hidden=\"true\"></i>%s</span><strong>%s</strong></button>\n",classes[i],classes[i],labels[classes[i]],percent(status_totals[classes[i]],total)
        print "</div></div>"
    }
    function top_table(first,last, i) {
        print "<table><thead><tr><th scope=\"col\">排名</th><th scope=\"col\">请求路径</th><th scope=\"col\" class=\"numeric\">次数</th><th scope=\"col\" class=\"numeric\">占请求</th></tr></thead><tbody>"
        for(i=first;i<=last;i++) printf "<tr><td class=\"rank\">%02d</td><td class=\"url-cell\"><code>%s</code><span class=\"url-meter\" aria-hidden=\"true\"><i style=\"width:%.3f%%\"></i></span></td><td class=\"numeric\">%s</td><td class=\"numeric secondary\">%s</td></tr>\n",i,escape(top_keys[i]),top_counts[1] ? 100*top_counts[i]/top_counts[1] : 0,number(top_counts[i]),percent(top_counts[i],total)
        print "</tbody></table>"
    }
    function error_table(first,last, i,key) {
        print "<div class=\"table-scroll\"><table class=\"error-table\"><thead><tr><th scope=\"col\">状态码</th><th scope=\"col\">请求路径</th><th scope=\"col\" class=\"numeric\">次数</th><th scope=\"col\" class=\"numeric\">占 5xx</th></tr></thead><tbody>"
        for(i=first;i<=last;i++) {
            key=error_keys[i]
            printf "<tr><td><span class=\"status-code error\">%s</span></td><td><code>%s</code></td><td class=\"numeric\">%s</td><td class=\"numeric secondary\">%s</td></tr>\n",escape(substr(key,1,3)),escape(substr(key,5)),number(error_counts[i]),percent(error_counts[i],errors)
        }
        print "</tbody></table></div>"
    }
    function chart(zone,id, idx,count,i,j,key,start,first,last,span,maximum,unit,ceiling,x,y,h,w,step,last_tick,anchor,line,area,segment,previous,prevx,xy) {
        count=zone_count[zone]
        for(i=1;i<=count;i++) idx[i]=zone_index[zone,i]
        for(i=2;i<=count;i++) {key=idx[i];j=i-1;while(j>0 && hours[idx[j]]>hours[key]) {idx[j+1]=idx[j];j--}idx[j+1]=key}
        start=count>48 ? count-47 : 1
        first=hour_number(hours[idx[start]]);last=hour_number(hours[idx[count]]);span=last-first+1
        maximum=0;for(i=start;i<=count;i++) if(hour_counts[idx[i]]>maximum) maximum=hour_counts[idx[i]]
        unit=1;while(maximum/unit>10) unit*=10
        ceiling=maximum ? int((maximum+unit-1)/unit)*unit : 1
        printf "<div class=\"chart-heading\"><span>%s</span><span>最高 <strong>%s</strong> 次 / 小时</span></div>\n",escape(zone_label(zone)),number(maximum)
        if(count>48) printf "<p class=\"chart-note\">图中显示最近 48 个有记录小时，完整 %d 个小时见下方数据表。</p>\n",count
        printf "<svg class=\"trend-chart\" viewBox=\"0 0 720 244\" role=\"img\" aria-labelledby=\"chart-title-%d chart-desc-%d\">\n",id,id
        printf "<title id=\"chart-title-%d\">%s 按小时请求量</title><desc id=\"chart-desc-%d\">横轴按实际小时排列，没有记录的小时留空，不补为零。聚焦数据点可查看计数，完整数字见逐小时表。</desc>\n",id,escape(zone_label(zone)),id
        printf "<defs><linearGradient id=\"area-fill-%d\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\"><stop offset=\"0%%\" stop-color=\"var(--accent)\" stop-opacity=\".26\"/><stop offset=\"100%%\" stop-color=\"var(--accent)\" stop-opacity=\".02\"/></linearGradient></defs>\n",id
        for(i=0;i<=4;i++) {
            y=184-144*i/4
            printf "<line x1=\"88\" y1=\"%.2f\" x2=\"704\" y2=\"%.2f\" class=\"chart-grid\"/><text x=\"76\" y=\"%.2f\" text-anchor=\"end\" class=\"chart-label\">%s</text>\n",y,y,y+4,number(ceiling*i/4)
        }
        line="";area="";segment=""
        for(i=start;i<=count;i++) {
            key=hours[idx[i]];x=88+616*(hour_number(key)-first+0.5)/span;y=184-144*hour_counts[idx[i]]/ceiling
            xy=sprintf("%.2f %.2f",x,y)
            if(i==start || hour_number(key)-previous>1) {
                if(segment!="") area=area segment sprintf(" L %.2f 184 Z ",prevx)
                segment=sprintf("M %.2f 184 L ",x) xy;line=line " M " xy
            } else {segment=segment " L " xy;line=line " L " xy}
            previous=hour_number(key);prevx=x
        }
        if(segment!="") area=area segment sprintf(" L %.2f 184 Z",prevx)
        printf "<path class=\"trend-area\" d=\"%s\" fill=\"url(#area-fill-%d)\"/><path class=\"trend-line\" d=\"%s\"/>\n",area,id,line
        w=616/span*0.72;if(w>24) w=24;if(w<1) w=1
        for(i=start;i<=count;i++) {
            key=hours[idx[i]];x=88+616*(hour_number(key)-first+0.5)/span
            h=144*hour_counts[idx[i]]/ceiling;y=184-h
            printf "<rect class=\"chart-bar\" x=\"%.2f\" y=\"%.2f\" width=\"%.2f\" height=\"%.2f\" rx=\"3\"><title>%s：%s 次</title></rect>\n",x-w/2,y,w,h,escape(hour_label(key)),number(hour_counts[idx[i]])
            printf "<circle class=\"trend-dot\" cx=\"%.2f\" cy=\"%.2f\" r=\"2.5\"/>\n",x,y
            printf "<rect class=\"chart-hit\" x=\"%.2f\" y=\"40\" width=\"%.2f\" height=\"144\" tabindex=\"0\" data-key=\"%s\" data-label=\"%s\" data-count=\"%.0f\" data-x=\"%.2f\" data-y=\"%.2f\" aria-label=\"%s，%s 次请求\"/>\n",x-616/span/2,616/span,escape(key),escape(hour_label(key)),hour_counts[idx[i]],x,y,escape(hour_label(key)),number(hour_counts[idx[i]])
        }
        step=int((count-start+1)/5);if(step<1) step=1;last_tick=-100
        for(i=start;i<=count;i++) {
            key=hours[idx[i]];x=88+616*(hour_number(key)-first+0.5)/span
            if(i!=start && i!=count && ((i-start)%step || x-last_tick<86 || 704-x<110)) continue
            if(i==count && i!=start && x-last_tick<100) continue
            anchor=(i==start ? "start" : (i==count ? "end" : "middle"))
            printf "<text x=\"%.2f\" y=\"207\" text-anchor=\"%s\" class=\"chart-label\">%s</text><text x=\"%.2f\" y=\"232\" text-anchor=\"%s\" class=\"chart-date\">%s</text>\n",x,anchor,substr(key,12,5),x,anchor,substr(key,6,5)
            last_tick=x
        }
        print "</svg>"
    }
    function heatmap( i,key,zone,daykey,ndays,dates,seen,bins,peak,first,d,h,v,intensity) {
        print "<section class=\"panel activity-panel\" id=\"activity\" aria-labelledby=\"activity-heading\"><div class=\"panel-heading activity-heading\"><div><h2 id=\"activity-heading\">小时热力</h2><p class=\"panel-description\">把一天的访问密度，变成一眼可读的时间切片</p></div><div class=\"heat-legend\"><span>低</span><i style=\"--opacity:.18\"></i><i style=\"--opacity:.4\"></i><i style=\"--opacity:.65\"></i><i style=\"--opacity:1\"></i><span>高 · 按图中峰值缩放</span></div></div>"
        if(!nhours) {print "<p class=\"empty\">暂无小时记录；未记录与零请求分别处理。</p></section>";return}
        for(i=1;i<=nhours;i++) {
            key=hours[i];daykey=substr(key,1,10) " " substr(key,20)
            if(!seen[daykey]++) dates[++ndays]=daykey
            bins[daykey,substr(key,12,2)+0]=hour_counts[i]
            if(hour_counts[i]>peak) peak=hour_counts[i]
        }
        first=ndays>7 ? ndays-6 : 1
        if(ndays>7) print "<p class=\"chart-note\">展示最近 7 个日期与时区分组，完整数据保留在逐小时表中。</p>"
        for(d=first;d<=ndays;d++) {
            daykey=dates[d];zone=substr(daykey,12)
            printf "<div class=\"heat-row\"><div class=\"heat-date\">%s<small>%s</small></div><div class=\"heat-cells\">\n",escape(substr(daykey,1,10)),escape(zone_label(zone))
            for(h=0;h<24;h++) {
                key=substr(daykey,1,10) sprintf("T%02d:00:00",h) zone
                if((daykey SUBSEP h) in bins) {
                    v=bins[daykey,h];intensity=peak ? .3+.7*v/peak : 0
                    printf "<span class=\"heat-cell%s\" tabindex=\"0\" style=\"--intensity:%.4f\" data-key=\"%s\" data-label=\"%s\" data-count=\"%.0f\" title=\"%s：%s 次\" aria-label=\"%s，%s 次请求\">%02d</span>\n",v ? "" : " is-zero",intensity,escape(key),escape(hour_label(key)),v,escape(hour_label(key)),number(v),escape(hour_label(key)),number(v),h
                } else printf "<span class=\"heat-cell is-missing\" title=\"%s：未记录\" aria-label=\"%s，未记录\">%02d</span>\n",escape(hour_label(key)),escape(hour_label(key)),h
            }
            print "</div></div>"
        }
        print "<p class=\"heat-selection\" id=\"heat-selection\" role=\"status\" aria-live=\"polite\">悬停或聚焦查看计数，点选小时可定位趋势图。虚线格表示未记录。</p></section>"
    }
    function metric_spark( i,x,y,peak,first,last,path) {
        if(nzones!=1 || nhours<2) return
        first=hour_number(first_hour);last=hour_number(last_hour)
        for(i=1;i<=nhours;i++) if(hour_counts[i]>peak) peak=hour_counts[i]
        for(i=1;i<=nhours;i++) {x=3+94*(hour_number(hours[i])-first)/(last-first ? last-first : 1);y=27-(peak ? 22*hour_counts[i]/peak : 0);path=path sprintf("%s %.2f %.2f",i==1 ? "M" : " L",x,y)}
        printf "<svg class=\"metric-spark\" viewBox=\"0 0 100 30\" aria-hidden=\"true\"><path d=\"%s\" fill=\"none\" stroke=\"#dfe4ff\" stroke-width=\"1.5\"/></svg>\n",path
    }
    NR==1 {
        sub(/\r$/,"");sub(/^\357\273\277/,"")
        if($0!="category,key,count") fail("表头应为 category,key,count")
        next
    }
    {
        sub(/\r$/,"")
        if(csv($0,f)!=3 || f[3] !~ /^[0-9]+$/) fail("第 " NR " 行不是合法的三列指标")
        c=f[1];k=f[2];v=f[3]+0
        if(c=="total") {total=v;seen_total++}
        else if(c=="unique_ip") {ips=v;seen_ips++}
        else if(c=="total_5xx") {errors=v;seen_errors++}
        else if(c=="top_url") {top_keys[++ntop]=k;top_counts[ntop]=v}
        else if(c=="status") {status_keys[++nstatus]=k;status_counts[nstatus]=v;status_totals[substr(k,1,1)]+=v}
        else if(c=="error_5xx") {error_keys[++nerrors]=k;error_counts[nerrors]=v}
        else if(c=="hour") {
            if(k !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:00:00[+-][0-9][0-9][0-9][0-9]$/) fail("小时格式无效")
            hours[++nhours]=k;hour_counts[nhours]=v;zone=substr(k,20)
            if(!zone_count[zone]) zones[++nzones]=zone
            zone_index[zone,++zone_count[zone]]=nhours
            if(nhours==1 || k<first_hour) first_hour=k
            if(nhours==1 || k>last_hour) last_hour=k
        }
    }
    END {
        if(invalid) exit 1
        if(seen_total!=1 || seen_ips!=1 || seen_errors!=1) {print "CSV面板: 总请求、独立IP和5xx总数必须各有一行" > "/dev/stderr";exit 1}
        print "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Logops · 访问日志报告</title><style>"
        print ":root{color-scheme:light;--paper:#f3f6fc;--surface:#fff;--surface-soft:#f7f9fd;--ink:#1b2944;--muted:#64728a;--line:#e5eaf3;--accent:#5968e9;--accent-soft:#eef0ff;--blue:#5968e9;--teal:#25a995;--coral:#df7083;--amber:#bd8a30;--ok:#218776;--error:#bb4c63;--shadow:0 4px 24px #283b6110;--ease:cubic-bezier(.2,0,0,1)}"
        print "*{box-sizing:border-box}html{scroll-behavior:auto;scroll-padding-top:104px}body{margin:0;background:var(--paper);color:var(--ink);font:14px/1.6 \"Segoe UI\",\"Microsoft YaHei\",\"Noto Sans CJK SC\",sans-serif}h1,h2,p{margin:0}h1{font-size:32px;font-weight:650;letter-spacing:-1px;line-height:1.3}h2{font-size:17px;font-weight:650;letter-spacing:-.25px}a{color:var(--accent);text-decoration:none}button,input,select{font:inherit}button,a,summary{touch-action:manipulation}button{cursor:pointer}button:disabled{cursor:default}button:focus-visible,a:focus-visible,summary:focus-visible,input:focus-visible,select:focus-visible,[tabindex]:focus-visible{outline:3px solid var(--accent);outline-offset:4px}button:not(:disabled){transition:transform 150ms ease-out,background-color 150ms ease-out,color 150ms ease-out}button:not(:disabled):active{transform:scale(.96)}[hidden]{display:none!important}[data-enhance]{display:none!important}.is-enhanced [data-enhance]{display:flex!important}.sr-only{position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap;border:0}.numeric{font-variant-numeric:tabular-nums;text-align:right;white-space:nowrap}.secondary{color:var(--muted)}.skip-link{position:fixed;top:10px;left:12px;z-index:100;transform:translateY(-150%);background:var(--surface);padding:10px 16px;border-radius:8px}.skip-link:focus{transform:translateY(0)}"
        print ".sidebar{position:fixed;inset:0 auto 0 0;width:208px;background:#1b2440;color:#e8edff;padding:33px 19px 24px;display:flex;flex-direction:column;z-index:5}.brand{display:flex;align-items:center;gap:11px;padding:0 12px;color:#fff}.brand-mark{width:35px;height:35px;background:#707cf1;border-radius:11px;padding:8px;color:#fff}.brand-name{font-size:26px;font-weight:700;letter-spacing:-1px}.sidebar-description{color:#adb9d5;font-size:12px;margin:13px 13px 40px}.nav-label{font-size:11px;color:#a1afce;padding:0 14px;margin-bottom:12px}.side-links{display:flex;flex-direction:column;gap:8px}.side-links a{display:flex;align-items:center;gap:12px;border-radius:9px;padding:11px 14px;min-height:44px;color:#c2cee7;font-size:13px;transition:background-color 150ms ease-out,color 150ms ease-out}.side-links svg{width:18px;height:18px;flex-shrink:0}.side-links a.is-current{background:#424e83;color:#fff;box-shadow:inset 3px 0 #9ba4ff}.sidebar-bottom{margin-top:auto;padding:20px 12px 0;border-top:1px solid #3c4764}.sidebar-bottom strong{font-size:12px;font-weight:500;color:#d5def5}.sidebar-bottom p{font-size:11px;color:#a6b4d1;margin-top:7px;line-height:1.9}.sidebar-bottom .sidebar-dot{display:inline-block;width:6px;height:6px;border-radius:50%;background:#99a7ff;margin-right:7px}"
        print "main{margin-left:208px;padding:0 32px 28px;max-width:1840px}.app-header{position:sticky;top:0;z-index:4;background:var(--paper);height:80px;display:flex;align-items:center;justify-content:space-between;gap:18px;border-bottom:1px solid var(--line)}.breadcrumb{font-size:12px;color:var(--muted)}.breadcrumb span{margin-left:13px;color:var(--ink)}.app-header nav{display:flex;gap:9px;align-items:center}.button{display:inline-flex;align-items:center;justify-content:center;gap:8px;min-height:38px;padding:8px 13px;border:1px solid #8c97ad;border-radius:8px;background:var(--surface);color:var(--ink);font-size:12px;font-weight:500;white-space:nowrap}.button.primary{background:#5968e9;border-color:#5968e9;color:#fff;box-shadow:0 3px 8px #5968e926}.button.icon-button{padding:8px;width:38px}.button svg{width:17px;height:17px}.intro{display:flex;align-items:center;justify-content:space-between;gap:22px;padding:29px 0 24px}.intro-description{font-size:13px;color:var(--muted);margin-top:8px}.range{font-size:12px;color:var(--muted);margin-top:9px}.source{text-align:right}.source-tag{display:inline-flex;align-items:center;gap:6px;border:1px solid #ddbd80;background:#fff5df;color:#8c6426;font-size:11px;padding:5px 10px;border-radius:6px;max-width:320px}.source-tag:before{content:\"\";width:5px;height:5px;border-radius:50%;background:currentColor;flex-shrink:0}.source-note{font-size:11px;color:var(--muted);margin-top:9px}.overview{display:grid;grid-template-columns:1.25fr 1fr 1fr 1fr;gap:17px;margin-bottom:22px}.metric{position:relative;min-width:0;min-height:151px;border:1px solid transparent;border-radius:13px;background:var(--surface);box-shadow:var(--shadow),0 0 0 1px var(--line);padding:20px 22px;overflow:hidden}.metric:first-child{background:#303b73;color:#fff;box-shadow:0 8px 18px #303b731c}.metric-label{display:block;color:var(--muted);font-size:12px;font-weight:500;padding-right:26px}.metric:first-child .metric-label,.metric:first-child .metric-note{color:#d4dcff}.metric-value{display:block;font-size:34px;line-height:1.3;font-weight:650;letter-spacing:-1px;margin:13px 0 8px;font-variant-numeric:tabular-nums}.metric:first-child .metric-value{font-size:38px}.metric-note{font-size:11px;color:var(--muted)}.metric-icon{position:absolute;top:18px;right:17px;width:28px;height:28px;padding:5px;border-radius:8px;background:var(--accent-soft);color:var(--accent)}.metric:first-child .metric-icon{color:#d5dcff;background:#525f97}.metric:nth-child(2) .metric-icon{background:#e8f6f0;color:#218776}.metric:nth-child(3) .metric-icon{background:#fff0f3;color:#bb4c63}.metric:nth-child(4) .metric-icon{background:#fdf4e6;color:#946d26}.text-error{color:var(--error)}.text-ok{color:var(--ok)}.metric-spark{display:block;width:100%;height:31px;position:absolute;bottom:7px;right:15px;max-width:100px;opacity:.55;pointer-events:none}"
        print ".analysis-grid{display:grid;grid-template-columns:minmax(0,1.75fr) minmax(300px,1fr);gap:22px;align-items:start;margin-bottom:22px}.details-grid{display:grid;grid-template-columns:minmax(0,1.15fr) minmax(0,1fr);gap:22px;align-items:start;margin-bottom:22px}.panel{min-width:0;padding:22px 24px;border:1px solid transparent;border-radius:13px;background:var(--surface);box-shadow:var(--shadow),0 0 0 1px var(--line)}.panel-heading{display:flex;align-items:center;justify-content:space-between;gap:14px;margin-bottom:18px}.panel-description{font-size:12px;color:var(--muted);margin-top:5px}.small-tag{font-size:11px;font-variant-numeric:tabular-nums;color:var(--muted);background:var(--surface-soft);border:1px solid var(--line);border-radius:6px;padding:4px 9px;white-space:nowrap}.trend-toolbar{display:flex;align-items:center;justify-content:space-between;gap:14px;margin-bottom:19px}.segmented{display:flex;gap:3px;background:var(--surface-soft);padding:4px;border:1px solid var(--line);border-radius:9px}.segmented button{border:0;background:transparent;color:var(--muted);font-size:11px;min-height:30px;padding:5px 11px;border-radius:6px}.segmented button[aria-pressed=true]{background:var(--surface);color:var(--accent);box-shadow:0 2px 5px #26355812}.replay-button{display:flex;align-items:center;gap:5px;border:0;background:transparent;color:var(--muted);font-size:11px;min-height:32px;padding:5px 7px}.replay-button svg{width:14px;height:14px}.chart-heading{display:flex;align-items:center;justify-content:space-between;gap:9px;color:var(--muted);font-size:11px;margin:0 0 5px}.chart-heading strong{color:var(--ink);font-weight:600}.chart-note{font-size:12px;color:var(--muted);margin:9px 0}.trend-chart{display:block;width:100%;height:auto;overflow:visible;margin-top:5px}.chart-grid{stroke:var(--line);stroke-dasharray:3 5}.chart-label{fill:var(--muted);font-size:13px}.chart-date{fill:var(--muted);font-size:11px}.chart-bar{fill:var(--accent);opacity:.85;transition:opacity 200ms ease-out}.trend-area{opacity:0;pointer-events:none;transition:opacity 200ms ease-out}.trend-dot{fill:var(--accent);opacity:0;pointer-events:none;transition:opacity 200ms ease-out}.is-enhanced #trend:not([data-view=bar]) .trend-dot{opacity:1}.trend-line{fill:none;stroke:var(--accent);stroke-width:2.8;stroke-linecap:round;stroke-linejoin:round;opacity:0;pointer-events:none;transition:opacity 200ms ease-out}.is-enhanced #trend:not([data-view=bar]) .chart-bar{opacity:0}.is-enhanced #trend:not([data-view=bar]) .trend-area,.is-enhanced #trend:not([data-view=bar]) .trend-line{opacity:1}.chart-hit{fill:transparent;cursor:crosshair;stroke:none}.chart-hit:focus{outline:none;fill:var(--accent);fill-opacity:.08}.chart-hit.is-selected{fill:var(--accent);fill-opacity:.1}.chart-crosshair{stroke:var(--accent);stroke-width:1.2;stroke-dasharray:4 4;pointer-events:none}.chart-focus-dot{fill:var(--accent);stroke:var(--surface);stroke-width:3;pointer-events:none}.chart-caption{font-size:11px;color:var(--muted);margin-top:0}.hour-details{border-top:1px solid var(--line);margin-top:13px;padding-top:4px}.chart-tooltip{position:fixed;z-index:40;pointer-events:none;min-width:174px;border:1px solid #cdd5e4;border-radius:9px;background:var(--surface);color:var(--ink);box-shadow:0 6px 28px #15233d26;padding:12px 14px;font-size:11px;opacity:0;transform:translateY(5px);transition:opacity 150ms ease-out,transform 150ms ease-out}.chart-tooltip.is-visible{opacity:1;transform:translateY(0)}.chart-tooltip strong{display:block;font-size:18px;line-height:1.4;margin-top:5px;font-weight:650;font-variant-numeric:tabular-nums}.chart-tooltip small{color:var(--muted);font-size:10px}"
        print ".status-overview{display:flex;align-items:center;justify-content:center;gap:19px;padding:3px 0 18px;margin-bottom:11px;border-bottom:1px solid var(--line)}.status-donut{width:151px;height:151px;flex-shrink:0;overflow:visible}.ring-bg{fill:none;stroke:var(--surface-soft);stroke-width:11}.ring-part{fill:none;stroke-width:11;transition:opacity 150ms ease-out,stroke-width 150ms ease-out;cursor:pointer}.ring-part.is-muted{opacity:.17}.ring-part.is-active{stroke-width:14}.ring-2{stroke:var(--teal)}.ring-3{stroke:var(--accent)}.ring-4{stroke:#dca649}.ring-5{stroke:var(--coral)}.ring-1{stroke:var(--muted)}.ring-total{fill:var(--ink);font-size:17px;font-weight:650;font-variant-numeric:tabular-nums}.ring-caption{fill:var(--muted);font-size:10px}.status-legend{display:flex;flex-direction:column;gap:6px;min-width:108px}.legend-row{display:flex;align-items:center;justify-content:space-between;gap:10px;width:100%;border:1px solid transparent;border-radius:5px;background:transparent;padding:5px;color:var(--muted);font-size:11px;text-align:left}.legend-row[aria-pressed=true]{background:var(--accent-soft);border-color:var(--accent)}.legend-row strong{color:var(--ink);font-size:11px;font-weight:600;font-variant-numeric:tabular-nums}.legend-name{display:flex;align-items:center;gap:6px;white-space:nowrap}.legend-dot{width:6px;height:6px;border-radius:2px;background:var(--teal);flex-shrink:0}.dot-3{background:var(--accent)}.dot-4{background:#dca649}.dot-5{background:var(--coral)}.dot-1{background:var(--muted)}.status-row{padding:7px 0}.status-line{display:flex;align-items:center;justify-content:space-between;gap:10px;font-size:12px}.status-label{display:flex;align-items:center;gap:8px;color:var(--muted)}.status-code{display:inline-block;white-space:nowrap;font-size:10px;font-weight:600;font-variant-numeric:tabular-nums;padding:2px 7px;border-radius:5px;background:var(--surface-soft)}.status-code.ok{background:#e8f5ee;color:#207e6e}.status-code.redirect{background:#eeefff;color:#535fc1}.status-code.warning{background:#fbf2e0;color:#8b651d}.status-code.error{background:#fdeef2;color:#a7445b}.status-count{color:var(--ink);font-variant-numeric:tabular-nums;white-space:nowrap}.status-count em{display:inline-block;text-align:right;min-width:39px;margin-left:8px;font-size:11px;font-style:normal;color:var(--muted)}.meter{display:none}.filter-reset{border:0;background:var(--surface-soft);color:var(--muted);font-size:11px;border-radius:6px;padding:5px 8px;min-height:30px}"
        print ".activity-panel{margin-bottom:22px}.activity-heading{align-items:flex-start}.heat-legend{display:flex;gap:6px;align-items:center;color:var(--muted);font-size:10px;margin-top:5px;white-space:nowrap}.heat-legend i{display:block;width:13px;height:13px;border-radius:3px;background:color-mix(in srgb,var(--accent) calc(var(--opacity,.2)*30%),var(--surface-soft))}.heat-row{display:flex;gap:16px;align-items:center;margin:13px 0}.heat-date{width:112px;flex-shrink:0;color:var(--ink);font-size:12px;font-weight:500}.heat-date small{display:block;font-size:10px;font-weight:400;color:var(--muted);margin-top:3px}.heat-cells{display:grid;grid-template-columns:repeat(24,minmax(0,1fr));gap:5px;flex:1;min-width:0}.heat-cell{display:flex;align-items:center;justify-content:center;aspect-ratio:1;min-height:24px;border:1px solid transparent;border-radius:5px;font-size:10px;font-variant-numeric:tabular-nums;background:color-mix(in srgb,var(--accent) calc(var(--intensity)*30%),var(--surface-soft));color:var(--ink);cursor:pointer;transition:transform 150ms ease-out,box-shadow 150ms ease-out}.heat-cell[data-count]{color:var(--ink);text-shadow:none}.heat-cell.is-missing{color:var(--muted);background:var(--surface-soft);border:1px dashed #a4aec1;cursor:default;text-shadow:none}.heat-cell.is-selected{box-shadow:0 0 0 2px var(--surface),0 0 0 4px var(--accent)}.heat-selection{color:var(--muted);font-size:11px;margin-top:15px}.heat-selection strong{color:var(--accent);font-weight:600}.activity-panel .panel-heading{margin-bottom:17px}"
        print "table{width:100%;border-collapse:collapse;font-size:12px}th{font-size:11px;color:var(--muted);font-weight:500;text-align:left;white-space:nowrap;background:var(--surface-soft)}th,td{padding:12px 8px;border-bottom:1px solid var(--line);vertical-align:middle}tbody tr:last-child td{border-bottom:0}th:first-child,td:first-child{padding-left:9px}th:last-child,td:last-child{padding-right:9px}code{font-family:Consolas,\"Noto Sans Mono\",monospace;font-size:11px;color:var(--ink);word-break:break-word;overflow-wrap:anywhere}.rank{color:var(--muted);font-size:11px;width:39px}.url-cell{width:48%}.url-meter{display:block;width:100%;height:3px;background:var(--accent-soft);margin-top:7px;border-radius:3px;overflow:hidden}.url-meter i{display:block;height:100%;background:var(--accent);opacity:.55}.share{display:flex;align-items:center;justify-content:flex-end;gap:8px}.share-meter{display:none}.error-table td:first-child{width:63px}.error-table td:nth-child(2){width:47%}.table-scroll{overflow-x:auto}.table-tools{display:flex;align-items:center;gap:9px;margin-bottom:16px;flex-wrap:wrap}.search-field{position:relative;flex:1;min-width:100px}.search-field svg{position:absolute;left:11px;top:11px;width:15px;height:15px;color:var(--muted);pointer-events:none}.search-field input{width:100%;height:38px;background:var(--surface);color:var(--ink);border:1px solid #8c97ad;border-radius:7px;padding:7px 10px 7px 34px;font-size:12px}.sort-field{display:flex;align-items:center;gap:6px;font-size:11px;color:var(--muted)}select{max-width:125px;min-height:38px;background:var(--surface);color:var(--ink);border:1px solid #8c97ad;border-radius:7px;padding:5px 6px;font-size:11px}.table-results{font-size:11px;color:var(--muted);margin-top:12px;display:flex;justify-content:space-between;gap:8px;align-items:center}.show-more{border:0;background:transparent;padding:7px 0;color:var(--accent);font-size:11px;min-height:31px}.empty-filter{padding:32px 12px;text-align:center;color:var(--muted);font-size:12px;background:var(--surface-soft);border-radius:8px}.empty{color:var(--muted);font-size:12px;padding:22px 0}.empty-chart{display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:235px;color:var(--muted);font-size:12px;gap:9px}.empty-chart strong{color:var(--ink);font-weight:500;font-size:16px}.empty-errors{display:flex;align-items:center;gap:10px;padding:24px 0}.empty-symbol{width:31px;height:31px;line-height:31px;text-align:center;border-radius:50%;background:#e7f5ee;color:#258471}details{font-size:12px}summary{cursor:pointer;color:var(--accent);padding:12px 0 2px;min-height:31px;list-style-position:inside}details[open]>summary{margin-bottom:9px}.hour-table td:first-child{font-size:12px;font-variant-numeric:tabular-nums;color:var(--muted)}.footer{display:flex;justify-content:space-between;gap:25px;font-size:10px;color:var(--muted);padding:1px 0 0}.footer p{max-width:94ch}.footer-brand{white-space:nowrap;font-weight:600;color:var(--accent)}"
        print ".is-entering{animation:page-enter 450ms var(--ease) both}.motion-enabled .is-replaying .trend-line,.motion-enabled .is-replaying .trend-area{animation:plot-draw 750ms var(--ease) both}.motion-enabled .is-replaying .chart-bar{animation:bar-draw 600ms var(--ease) both;transform-origin:center bottom;transform-box:fill-box}.motion-enabled .is-replaying .ring-part{animation:ring-enter 550ms ease-out both}@keyframes page-enter{from{opacity:.5;transform:translateY(8px)}to{opacity:1;transform:translateY(0)}}@keyframes plot-draw{from{clip-path:inset(0 100% 0 0)}to{clip-path:inset(0)}}@keyframes bar-draw{from{transform:scaleY(.1)}to{transform:scaleY(1)}}@keyframes ring-enter{from{opacity:.1}to{opacity:1}}"
        print "@media(hover:hover){.side-links a:hover{color:#fff;background:#303d63}.button:hover{background:var(--surface-soft)}.button.primary:hover{background:#4858d5}.legend-row:hover{background:var(--surface-soft)}.filter-reset:hover{background:var(--accent-soft);color:var(--accent)}.heat-cell[data-count]:hover{transform:translateY(-3px);box-shadow:0 4px 9px #303b7326}.table-scroll tbody tr:hover,tbody tr:hover{background:var(--surface-soft)}.replay-button:hover{color:var(--accent)}}"
        print "@media(min-width:1500px){main{padding-left:40px;padding-right:40px}.overview{gap:22px}.analysis-grid{grid-template-columns:minmax(0,1.9fr) minmax(330px,1fr)}}@media(max-width:1220px){.sidebar{width:178px;padding-left:14px;padding-right:14px}main{margin-left:178px;padding-left:24px;padding-right:24px}.metric{padding:19px 17px}.metric-value{font-size:29px}.metric:first-child .metric-value{font-size:33px}.overview{gap:13px}.analysis-grid{grid-template-columns:minmax(0,1.45fr) minmax(284px,1fr)}.panel{padding:20px}.status-donut{width:129px;height:129px}.status-overview{gap:8px}.status-legend{min-width:103px}.details-grid{grid-template-columns:1fr}.heat-cells{gap:4px}.heat-date{width:100px}.heat-cell{border-radius:4px;font-size:9px}.heat-row{gap:10px}.legend-row{font-size:10px}}"
        print "@media(max-width:960px){.sidebar{width:74px;padding:26px 12px}.brand{padding:0;justify-content:center}.brand-name,.sidebar-description,.nav-label,.side-links span,.sidebar-bottom{display:none}.side-links{margin-top:37px;gap:11px}.side-links a{padding:11px 6px;justify-content:center}.side-links a svg{width:21px;height:21px}main{margin-left:74px;padding-left:23px;padding-right:23px}.overview{grid-template-columns:repeat(2,minmax(0,1fr));gap:17px}.metric{padding:20px}.metric-value{font-size:34px}.metric:first-child .metric-value{font-size:37px}.analysis-grid{grid-template-columns:1fr}.status-overview{justify-content:flex-start;gap:34px}.status-donut{width:150px;height:150px}.status-legend{width:180px}.status-row{padding:8px 0}.heat-row{align-items:flex-start;flex-direction:column;gap:10px}.heat-date{width:auto;display:flex;gap:10px;align-items:center}.heat-date small{margin-top:0}.heat-cells{width:100%;gap:5px}.heat-cell{font-size:10px}.source-tag{max-width:260px}.intro{gap:15px}}"
        print "@media(max-width:560px){html{scroll-padding-top:87px}.sidebar{position:static;width:100%;height:63px;padding:14px 16px;display:block}.brand{justify-content:flex-start}.brand-name{display:block;font-size:23px}.brand-mark{width:31px;height:31px;padding:7px}.side-links{display:none}main{margin:0;padding:0 15px 25px}.app-header{height:65px;gap:10px}.breadcrumb{font-size:10px}.breadcrumb span{margin-left:5px}.app-header nav{gap:7px}.button{font-size:10px;min-height:34px;padding:7px 8px}.button.icon-button{width:34px;padding:7px}.button svg{width:15px;height:15px}.app-header .report-link{display:none}.intro{display:block;padding:23px 0 21px}h1{font-size:28px}.intro-description{font-size:12px}.range{font-size:10px;line-height:1.8}.source{text-align:left;margin-top:12px}.source-tag{font-size:10px;max-width:none}.source-note{display:none}.overview{gap:12px;margin-bottom:19px}.metric{padding:16px;min-height:143px}.metric-label{font-size:11px}.metric-value,.metric:first-child .metric-value{font-size:29px;margin-top:15px}.metric-note{font-size:10px;display:block;line-height:1.5;padding-right:0}.metric-icon{width:24px;height:24px;right:12px;top:12px}.metric-spark{max-width:75px;height:22px;bottom:8px;right:10px}.metric:first-child .metric-note{max-width:85px}.panel{padding:19px 16px;border-radius:11px}.analysis-grid,.details-grid{gap:19px;margin-bottom:19px}.panel-heading{gap:10px;align-items:flex-start}.panel-description{font-size:11px}.small-tag{font-size:10px;padding:4px 7px}.trend-toolbar{gap:8px;margin-bottom:16px}.segmented button{min-height:34px;font-size:11px;padding:5px 11px}.replay-button{min-height:34px;font-size:10px;padding:5px}.chart-heading{font-size:10px}.chart-label{font-size:24px}.chart-date{font-size:21px}.chart-caption{font-size:10px;line-height:1.6}.status-overview{justify-content:center;gap:21px}.status-donut{width:140px;height:140px}.status-legend{width:auto;min-width:112px}.legend-row{font-size:11px;min-height:34px}.legend-row strong{font-size:11px}.status-line{font-size:12px}.status-count em{font-size:11px}.status-row{padding:8px 0}.activity-panel{margin-bottom:19px}.activity-heading{display:block}.heat-legend{margin-top:13px}.heat-cells{grid-template-columns:repeat(12,minmax(0,1fr));gap:7px}.heat-cell{min-height:30px;font-size:10px;border-radius:5px}.heat-date{font-size:12px}.heat-selection{font-size:11px;line-height:1.8}.table-tools{gap:8px}.search-field input{font-size:12px;min-height:40px}.sort-field{font-size:10px}select{min-height:40px;max-width:106px;font-size:10px}th,td{padding:12px 5px}th{font-size:10px}code{font-size:10px}.rank{width:29px}.url-cell{width:43%}.error-table td:first-child{width:52px}.error-table td:nth-child(2){width:auto}.table-results{font-size:10px}.footer{font-size:9px;display:block;line-height:1.8}.footer-brand{display:block;margin-top:10px}}"
        print "@media(prefers-reduced-motion:reduce){html{scroll-behavior:auto}*,*:before,*:after{animation:none!important;transition-duration:0ms!important}.chart-tooltip{transform:none}.is-entering{transform:none;opacity:1}}"
        print "@media(min-width:961px){.analysis-grid>.panel{min-height:500px}}"
        print ".reading-progress{position:absolute;bottom:-1px;left:0;right:0;height:2px;background:transparent;pointer-events:none;overflow:hidden}.reading-progress span{display:block;width:100%;height:100%;background:var(--accent);transform:scaleX(0);transform-origin:left}.back-to-top{position:fixed;right:25px;bottom:24px;z-index:15;width:43px;height:43px;display:flex;align-items:center;justify-content:center;background:var(--surface);color:var(--accent);border:1px solid #8c97ad;border-radius:12px;box-shadow:0 5px 20px #26345118;opacity:0;visibility:hidden;transform:translateY(8px);transition:opacity 150ms ease-out,transform 250ms var(--ease),visibility 150ms}.back-to-top.is-visible{opacity:1;visibility:visible;transform:translateY(0)}.back-to-top svg{width:18px;height:18px}.scroll-pending{opacity:0;transform:translateY(16px);transition:opacity 350ms ease-out,transform 450ms var(--ease)}.scroll-pending.is-revealed{opacity:1;transform:translateY(0)}"
        print "@media(max-width:560px){.back-to-top{right:15px;bottom:16px;width:40px;height:40px}.app-header{background:var(--paper)}}"
        print "@media(prefers-reduced-motion:reduce){.scroll-pending{opacity:1;transform:none}.back-to-top{transform:none}}"
        print "</style></head><body><a class=\"skip-link\" href=\"#overview\">跳到报告内容</a><aside class=\"sidebar\"><a class=\"brand\" href=\"#overview\" aria-label=\"Logops 分析总览\"><svg class=\"brand-mark\" viewBox=\"0 0 24 24\" aria-hidden=\"true\"><path d=\"M3 17V7m6 13V4m6 12V8m6 11V5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.4\" stroke-linecap=\"round\"/></svg><span class=\"brand-name\">logops</span></a><p class=\"sidebar-description\">每次访问，都有迹可循</p><p class=\"nav-label\">日志工作空间</p><nav class=\"side-links\" aria-label=\"报告章节\"><a href=\"#overview\" aria-label=\"分析总览\" class=\"is-current\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><rect x=\"3\" y=\"3\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"14\" y=\"3\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"3\" y=\"14\" width=\"7\" height=\"7\" rx=\"1\"/><rect x=\"14\" y=\"14\" width=\"7\" height=\"7\" rx=\"1\"/></svg><span>分析总览</span></a><a href=\"#trend\" aria-label=\"访问趋势\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"M3 16h3V8h4v12h4V4h4v12h3\"/></svg><span>访问趋势</span></a><a href=\"#status\" aria-label=\"响应分析\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><circle cx=\"12\" cy=\"12\" r=\"9\"/><path d=\"M12 3v9h9\"/></svg><span>响应分析</span></a><a href=\"#activity\" aria-label=\"小时热力\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2\"/><path d=\"M3 10h18M9 10v10m6-10v10\"/></svg><span>小时热力</span></a><a href=\"#top\" aria-label=\"热门路径\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"M8 6h13M8 12h13M8 18h13M3 6h1M3 12h1M3 18h1\"/></svg><span>热门路径</span></a><a href=\"#errors\" aria-label=\"错误定位\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"m12 3 10 18H2L12 3Z\"/><path d=\"M12 9v5m0 3v1\"/></svg><span>错误定位</span></a></nav><div class=\"sidebar-bottom\"><strong><i class=\"sidebar-dot\" aria-hidden=\"true\"></i>离线分析报告</strong><p>当前数据来自 CSV<br>重新分析日志后更新</p></div></aside><main><header class=\"app-header\"><div class=\"breadcrumb\">工作空间<span>/ 访问分析</span></div><nav aria-label=\"报告文件\"><a class=\"button report-link\" href=\"report.md\">文字报告</a><a class=\"button primary\" href=\"summary.csv\" download>下载 CSV</a></nav><div class=\"reading-progress\" aria-hidden=\"true\"><span id=\"reading-progress\"></span></div></header>"
        print "<div class=\"intro\"><div><h1>流量洞察</h1><p class=\"intro-description\">访问、响应与异常，汇总于这一份日志报告。</p>"
        if(nzones==1) printf "<p class=\"range\">统计小时：%s — %s　%s</p>\n",escape(substr(first_hour,1,10) " " substr(first_hour,12,5)),escape(substr(first_hour,1,10)==substr(last_hour,1,10) ? substr(last_hour,12,5) : substr(last_hour,1,10) " " substr(last_hour,12,5)),escape(zone_label(zones[1]))
        else if(nzones>1) printf "<p class=\"range\">%d 个小时分组，%d 个原始时区 · 按时区分别展示</p>\n",nhours,nzones
        else print "<p class=\"range\">暂无小时记录</p>"
        printf "</div><div class=\"source\"><div class=\"source-tag\">%s</div><p class=\"source-note\">离线统计 · 重新分析日志后更新</p></div></div>\n",escape(source_label!="" ? source_label : "来源：日志分析生成的 summary.csv")
        print "<section class=\"overview\" id=\"overview\" aria-label=\"核心指标\">"
        printf "<div class=\"metric\"><svg class=\"metric-icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"M3 16h3V8h4v12h4V4h4v12h3\"/></svg><span class=\"metric-label\">总请求数</span><strong class=\"metric-value\">%s</strong><span class=\"metric-note\">每行日志对应一次请求</span>\n",number(total)
        metric_spark(); print "</div>"
        printf "<div class=\"metric\"><svg class=\"metric-icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><circle cx=\"12\" cy=\"12\" r=\"9\"/><path d=\"M3 12h18M12 3c5 5 5 13 0 18-5-5-5-13 0-18Z\"/></svg><span class=\"metric-label\">独立 IP</span><strong class=\"metric-value\">%s</strong><span class=\"metric-note\">来源 IP 去重，非访客人数</span></div>\n",number(ips)
        printf "<div class=\"metric\"><svg class=\"metric-icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"m12 3 10 18H2L12 3Z\"/><path d=\"M12 9v5m0 3v1\"/></svg><span class=\"metric-label\">5xx 请求</span><strong class=\"metric-value %s\">%s</strong><span class=\"metric-note\">服务端错误响应</span></div>\n",errors ? "text-error" : "text-ok",number(errors)
        printf "<div class=\"metric\"><svg class=\"metric-icon\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" aria-hidden=\"true\"><path d=\"M6 18 18 6\"/><circle cx=\"7\" cy=\"7\" r=\"2\"/><circle cx=\"17\" cy=\"17\" r=\"2\"/></svg><span class=\"metric-label\">5xx 错误率</span><strong class=\"metric-value %s\">%s</strong><span class=\"metric-note\">%s</span></div></section>\n",errors ? "text-error" : "text-ok",percent(errors,total),total ? "5xx 请求 / 全部请求" : "没有请求，暂不计算比例"
        print "<div class=\"analysis-grid\"><section class=\"panel\" id=\"trend\" aria-labelledby=\"trend-heading\"><div class=\"panel-heading\"><div><h2 id=\"trend-heading\">按小时请求量</h2><p class=\"panel-description\">观察流量分布，保留日志原始时区</p></div>"
        printf "<span class=\"small-tag\">%d 个小时分组</span></div>\n",nhours
        print "<div class=\"trend-toolbar\" data-enhance><div class=\"segmented\" role=\"group\" aria-label=\"趋势图类型\"><button type=\"button\" data-view-button=\"area\" aria-pressed=\"true\">面积图</button><button type=\"button\" data-view-button=\"bar\" aria-pressed=\"false\">柱状图</button></div><button type=\"button\" class=\"replay-button\" id=\"replay-chart\"><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><path d=\"M3 11a9 9 0 1 1 2.4 7M3 4v7h7\"/></svg>重播动效</button></div>"
        if(!nhours) print "<div class=\"empty-chart\"><strong>暂无小时数据</strong><span>分析包含有效请求的日志后显示趋势</span></div>"
        for(z=1;z<=nzones;z++) chart(zones[z],z)
        print "<p class=\"chart-caption\" id=\"chart-mode-caption\" data-enhance>面积图 · 未记录小时保留间隔，不补零</p>"

        if(nhours) {
            printf "<details class=\"hour-details\"><summary>查看逐小时数据（%d 行）</summary><div class=\"table-scroll\"><table class=\"hour-table\"><thead><tr><th scope=\"col\">日期、小时与时区</th><th scope=\"col\" class=\"numeric\">请求数</th></tr></thead><tbody>\n",nhours
            for(i=1;i<=nhours;i++) printf "<tr><td>%s</td><td class=\"numeric\">%s</td></tr>\n",escape(hour_label(hours[i])),number(hour_counts[i])
            print "</tbody></table></div></details>"
        }
        print "</section><section class=\"panel\" id=\"status\" aria-labelledby=\"status-heading\"><div class=\"panel-heading\"><div><h2 id=\"status-heading\">HTTP 状态分布</h2><p class=\"panel-description\">各状态码占全部请求的比例</p></div><button type=\"button\" class=\"filter-reset\" id=\"reset-status\" data-enhance>全部状态</button></div>"
        status_ring()
        if(!nstatus) print "<p class=\"empty\">当前日志中没有状态码记录。</p>"
        for(i=1;i<=nstatus;i++) {
            code=status_keys[i];value=status_counts[i];class=status_class(code)
            printf "<div class=\"status-row\" data-code=\"%s\" data-class=\"%s\" data-count=\"%.0f\"><div class=\"status-line\"><div class=\"status-label\"><span class=\"status-code %s\">%s</span><span>%s</span></div><span class=\"status-count\">%s<em>%s</em></span></div><div class=\"meter\" aria-hidden=\"true\"><span class=\"%s\" style=\"width:%.3f%%\"></span></div></div>\n",escape(code),substr(code,1,1),value,class,escape(code),escape(status_name(code)),number(value),percent(value,total),class,total ? 100*value/total : 0
        }
        print "</section></div>"
        heatmap()
        print "<div class=\"details-grid\"><section class=\"panel\" id=\"top\" aria-labelledby=\"top-heading\"><div class=\"panel-heading\"><div><h2 id=\"top-heading\">访问最多的页面</h2><p class=\"panel-description\">完整路径保留查询参数，按请求次数排名</p></div>"
        printf "<span class=\"small-tag\">%d 个 URL</span></div>\n",ntop
        print "<div class=\"table-tools\" data-enhance><label class=\"search-field\"><span class=\"sr-only\">搜索热门路径</span><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><circle cx=\"10.5\" cy=\"10.5\" r=\"6.5\"/><path d=\"m16 16 4.5 4.5\"/></svg><input type=\"search\" id=\"top-search\" placeholder=\"搜索请求路径\" autocomplete=\"off\"></label><label class=\"sort-field\">排序<select id=\"top-sort\"><option value=\"count\">请求数从高到低</option><option value=\"path\">路径字母顺序</option></select></label></div>"
        if(ntop) {
            top_table(1,ntop>5 ? 5 : ntop)
            if(ntop>5) {printf "<details><summary>展开其余 %d 个 URL</summary>\n",ntop-5;top_table(6,ntop);print "</details>"}
        } else print "<p class=\"empty\">当前日志中没有 URL 记录。</p>"
        print "<p id=\"top-empty\" class=\"empty-filter\" hidden>没有匹配的路径，试试其他关键词。</p><div class=\"table-results\" data-enhance><span id=\"top-results\" role=\"status\" aria-live=\"polite\"></span><button type=\"button\" class=\"show-more\" id=\"top-more\">显示全部</button></div>"
        print "</section><section class=\"panel\" id=\"errors\" aria-labelledby=\"errors-heading\"><div class=\"panel-heading\"><div><h2 id=\"errors-heading\">5xx 错误明细</h2><p class=\"panel-description\">按状态码与请求路径聚合，定位服务端错误</p></div>"
        printf "<span class=\"small-tag\">%s 次请求</span></div>\n",number(errors)
        print "<div class=\"table-tools\" data-enhance><label class=\"search-field\"><span class=\"sr-only\">搜索错误路径</span><svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linecap=\"round\" stroke-linejoin=\"round\" aria-hidden=\"true\"><circle cx=\"10.5\" cy=\"10.5\" r=\"6.5\"/><path d=\"m16 16 4.5 4.5\"/></svg><input type=\"search\" id=\"errors-search\" placeholder=\"搜索错误路径\" autocomplete=\"off\"></label><label class=\"sort-field\">状态<select id=\"error-code\"><option value=\"all\">全部 5xx</option>"
        for(i=1;i<=nstatus;i++) if(substr(status_keys[i],1,1)=="5") printf "<option value=\"%s\">%s</option>\n",escape(status_keys[i]),escape(status_keys[i])
        print "</select></label></div>"
        if(nerrors) {
            error_table(1,nerrors>5 ? 5 : nerrors)
            if(nerrors>5) {printf "<details><summary>展开其余 %d 条错误明细</summary>\n",nerrors-5;error_table(6,nerrors);print "</details>"}
        } else print "<div class=\"empty-errors\"><span class=\"empty-symbol\" aria-hidden=\"true\">✓</span><p class=\"empty\">当前日志中没有 5xx 记录。</p></div>"
        print "<p id=\"errors-empty\" class=\"empty-filter\" hidden>没有匹配的错误路径，可切换状态码或清空关键词。</p><div class=\"table-results\" data-enhance><span id=\"errors-results\" role=\"status\" aria-live=\"polite\"></span><button type=\"button\" class=\"show-more\" id=\"errors-more\">显示全部</button></div>"
        print "</section></div><footer class=\"footer\"><div><p>数据来源：summary.csv。完整 URL 保留查询串，小时保留原日志日期与时区；未记录小时不补零。</p><p>统计小时为聚合范围。页面不自动刷新，数据来源于样例还是真实日志，取决于分析时使用的输入文件。</p></div><span class=\"footer-brand\">logops / 日志分析</span></footer></main>"
    }' "$1" > "$2" || return
    cat >> "$2" <<'LOGOPS_INTERACTIONS'
<script id="logops-interactions">
(() => {
  'use strict';
  const root = document.documentElement;
  const $ = (selector, scope = document) => scope.querySelector(selector);
  const $$ = (selector, scope = document) => [...scope.querySelectorAll(selector)];
  const format = value => Number(value).toLocaleString('en-US');
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  root.classList.add('is-enhanced');
  root.classList.toggle('motion-enabled', !reduceMotion.matches);
  root.dataset.theme = 'light';

  const trend = $('#trend');
  const viewButtons = $$('[data-view-button]');
  viewButtons.forEach(button => button.addEventListener('click', () => {
    trend.dataset.view = button.dataset.viewButton;
    viewButtons.forEach(other => other.setAttribute('aria-pressed', String(other === button)));
    $('#chart-mode-caption').textContent = button.dataset.viewButton === 'bar' ? '柱状图 · 每柱代表一个有记录小时' : '面积图 · 未记录小时保留间隔，不补零';
  }));
  const hits = $$('.chart-hit');
  if (!hits.length) viewButtons.forEach(button => { button.disabled = true; });
  const tooltip = document.createElement('div');
  tooltip.className = 'chart-tooltip';
  tooltip.id = 'logops-tooltip';
  tooltip.setAttribute('role', 'tooltip');
  tooltip.hidden = true;
  document.body.append(tooltip);
  let pinned = null;
  function hideTooltip() { tooltip.classList.remove('is-visible'); tooltip.hidden = true; }
  function showTooltip(target, label, value, caption = '次请求 · 当前 CSV 中的统计值') {
    const title = document.createElement('span'); title.textContent = label;
    const count = document.createElement('strong'); count.textContent = format(value);
    const note = document.createElement('small'); note.textContent = caption;
    tooltip.replaceChildren(title, count, note);
    tooltip.hidden = false;
    const box = target.getBoundingClientRect();
    const width = tooltip.offsetWidth; const height = tooltip.offsetHeight;
    const x = Math.max(10, Math.min(innerWidth - width - 10, box.left + box.width / 2 - width / 2));
    const y = box.top > height + 18 ? box.top - height - 12 : Math.min(innerHeight - height - 10, box.bottom + 12);
    tooltip.style.left = `${x}px`; tooltip.style.top = `${Math.max(10, y)}px`;
    tooltip.classList.add('is-visible');
  }
  const svgElement = (name, attrs) => {
    const node = document.createElementNS('http://www.w3.org/2000/svg', name);
    Object.entries(attrs).forEach(([key, value]) => node.setAttribute(key, String(value)));
    return node;
  };
  function clearMarkers() { $$('.chart-crosshair,.chart-focus-dot').forEach(node => node.remove()); }
  function markHour(node) {
    clearMarkers();
    const hit = hits.find(item => item.dataset.key === node.dataset.key);
    if (!hit) return;
    const svg = hit.closest('svg');
    svg.append(svgElement('line', {class:'chart-crosshair',x1:hit.dataset.x,x2:hit.dataset.x,y1:40,y2:184}));
    svg.append(svgElement('circle', {class:'chart-focus-dot',cx:hit.dataset.x,cy:hit.dataset.y,r:5}));
  }
  function clearSelection() {
    pinned = null;
    $$('.chart-hit,.heat-cell').forEach(node => { node.classList.remove('is-selected'); if (node.hasAttribute('aria-pressed')) node.setAttribute('aria-pressed','false'); });
    clearMarkers(); hideTooltip();
    if ($('#heat-selection')) $('#heat-selection').textContent = '悬停或聚焦查看计数，点选小时可定位趋势图。虚线格表示未记录。';
  }
  function pinHour(node) {
    const key = node.dataset.key;
    if (pinned && pinned.dataset.key === key) { clearSelection(); return; }
    clearSelection(); pinned = node;
    $$('.chart-hit,.heat-cell').filter(item => item.dataset.key === key).forEach(item => { item.classList.add('is-selected'); item.setAttribute('aria-pressed','true'); });
    markHour(node);
    showTooltip(node, node.dataset.label, Number(node.dataset.count));
    $('#heat-selection').textContent = `${node.dataset.label}：${format(node.dataset.count)} 次请求。按 Esc 取消选中。`;
  }
  [...hits, ...$$('.heat-cell[data-count]')].forEach(node => {
    node.setAttribute('role','button'); node.setAttribute('aria-pressed','false');
    node.addEventListener('pointerenter', () => { markHour(node); showTooltip(node,node.dataset.label,Number(node.dataset.count)); });
    node.addEventListener('pointerleave', () => { if (pinned) { markHour(pinned); showTooltip(pinned,pinned.dataset.label,Number(pinned.dataset.count)); } else { clearMarkers(); hideTooltip(); } });
    node.addEventListener('focus', () => { markHour(node); showTooltip(node,node.dataset.label,Number(node.dataset.count)); });
    node.addEventListener('blur', () => { if (!pinned) { clearMarkers(); hideTooltip(); } });
    node.addEventListener('click', () => pinHour(node));
    node.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); pinHour(node); }
      if (node.classList.contains('chart-hit') && ['ArrowLeft','ArrowRight'].includes(event.key)) {
        event.preventDefault(); const index=hits.indexOf(node); const direction=event.key==='ArrowRight'?1:-1;
        hits[Math.max(0,Math.min(hits.length-1,index+direction))].focus();
      }
    });
  });
  document.addEventListener('keydown', event => { if (event.key === 'Escape') clearSelection(); });
  window.addEventListener('scroll', hideTooltip, {passive:true});
  window.addEventListener('resize', hideTooltip);

  const statusRows = $$('#status .status-row');
  const rings = $$('.ring-part');
  const legendButtons = $$('.legend-row');
  const total = statusRows.reduce((sum,row) => sum + Number(row.dataset.count),0);
  const categoryTotals = new Map();
  statusRows.forEach(row => categoryTotals.set(row.dataset.class,(categoryTotals.get(row.dataset.class)||0)+Number(row.dataset.count)));
  let statusSelection = null;
  const classNames = {'1':'信息响应','2':'成功响应','3':'重定向','4':'客户端错误','5':'服务端错误'};
  function ringFocus(category) {
    rings.forEach(ring => {ring.classList.toggle('is-muted',!!category && ring.dataset.status!==category);ring.classList.toggle('is-active',ring.dataset.status===category);});
    if ($('.ring-total')) {
      $('.ring-total').textContent = format(category ? categoryTotals.get(category)||0 : total);
      $('.ring-caption').textContent = category ? `${category}xx ${classNames[category]}` : '总请求';
    }
  }
  function selectStatus(category) {
    statusSelection = category === statusSelection ? null : category;
    statusRows.forEach(row => {row.hidden=!!statusSelection && row.dataset.class!==statusSelection;});
    legendButtons.forEach(button => button.setAttribute('aria-pressed',String(button.dataset.status===statusSelection)));
    $('#reset-status').textContent = statusSelection ? '显示全部' : '全部状态';
    ringFocus(statusSelection);
  }
  legendButtons.forEach(button => {
    button.addEventListener('click',()=>selectStatus(button.dataset.status));
    button.addEventListener('pointerenter',()=>ringFocus(button.dataset.status));
    button.addEventListener('pointerleave',()=>ringFocus(statusSelection));
    button.addEventListener('focus',()=>ringFocus(button.dataset.status));
    button.addEventListener('blur',()=>ringFocus(statusSelection));
  });
  rings.forEach(ring => {
    ring.setAttribute('tabindex','0');ring.setAttribute('role','button');
    ring.setAttribute('aria-label',`查看 ${ring.dataset.status}xx ${classNames[ring.dataset.status]}`);
    ring.addEventListener('click',()=>selectStatus(ring.dataset.status));
    ring.addEventListener('pointerenter',()=>ringFocus(ring.dataset.status));
    ring.addEventListener('pointerleave',()=>ringFocus(statusSelection));
    ring.addEventListener('keydown',event=>{if(event.key==='Enter'||event.key===' '){event.preventDefault();selectStatus(ring.dataset.status);}});
  });
  $('#reset-status').addEventListener('click',()=>{statusSelection=null;selectStatus(null);});

  function enhanceTable(id, kind) {
    const section = $(`#${id}`); const firstTable = $('table',section);
    const allRows = $$('tbody tr',section).map((node,index)=>({node,index,url:$('code',node)?.textContent||'',count:Number(node.cells[2].textContent.replaceAll(',','')),code:kind==='error'?node.cells[0].textContent.trim():''}));
    const search = $(`#${id}-search`);const sort=$(`#${id}-sort`);const status=$('#error-code');
    const result=$(`#${id}-results`);const more=$(`#${id}-more`);const empty=$(`#${id}-empty`);
    if (!firstTable || !allRows.length) { if(search) search.disabled=true;if(sort) sort.disabled=true;if(kind==='error'&&status) status.disabled=true;more.hidden=true;result.textContent='暂无可筛选的数据';return; }
    const body=$('tbody',firstTable);
    $$('details',section).forEach(details=>{details.hidden=true;});
    allRows.forEach(row=>row.node.remove());
    let expanded=false;
    function render() {
      const query=search.value.trim().toLocaleLowerCase();
      const filtered=allRows.filter(row=>row.url.toLocaleLowerCase().includes(query)&&(kind!=='error'||status.value==='all'||row.code===status.value));
      filtered.sort((a,b)=>sort&&sort.value==='path'?a.url.localeCompare(b.url):b.count-a.count||a.index-b.index);
      const visible=expanded?filtered:filtered.slice(0,5);
      const fragment=document.createDocumentFragment();visible.forEach(row=>fragment.append(row.node));body.replaceChildren(fragment);
      firstTable.closest('.table-scroll') ? firstTable.closest('.table-scroll').hidden=!filtered.length : firstTable.hidden=!filtered.length;
      empty.hidden=filtered.length>0;
      result.textContent=`${kind==='error'?'错误明细':'热门路径'}：找到 ${filtered.length} 条，显示 ${visible.length} 条`;
      more.hidden=filtered.length<=5;more.textContent=expanded?'收起明细':`显示全部 ${filtered.length} 条`;
    }
    search.addEventListener('input',()=>{expanded=false;render();});
    if(sort) sort.addEventListener('change',render);
    if(kind==='error') status.addEventListener('change',()=>{expanded=false;render();});
    more.addEventListener('click',()=>{expanded=!expanded;render();});
    render();
  }
  enhanceTable('top','path');enhanceTable('errors','error');

  const navLinks=$$('.side-links a');
  const sectionEntries=navLinks.map(link=>({link,id:link.hash.slice(1),node:document.getElementById(link.hash.slice(1))})).filter(entry=>entry.node);
  let activeId='overview';let scrollFrame=0;let scrollToken=0;let navigationLock=null;
  const header=$('.app-header');
  const topButton=document.createElement('button');topButton.type='button';topButton.className='back-to-top';topButton.setAttribute('aria-label','回到报告顶部');
  const topIcon=svgElement('svg',{viewBox:'0 0 24 24','aria-hidden':'true',fill:'none',stroke:'currentColor','stroke-width':1.8,'stroke-linecap':'round','stroke-linejoin':'round'});
  topIcon.append(svgElement('path',{d:'m6 14 6-6 6 6M12 8v12'}));topButton.append(topIcon);document.body.append(topButton);
  function markNavigation(id){activeId=id;navLinks.forEach(link=>{const active=link.hash==='#'+id;link.classList.toggle('is-current',active);if(active)link.setAttribute('aria-current','location');else link.removeAttribute('aria-current');});}
  function readScroll(){
    scrollFrame=0;
    const max=Math.max(1,document.documentElement.scrollHeight-innerHeight);
    $('#reading-progress').style.transform=`scaleX(${Math.max(0,Math.min(1,scrollY/max))})`;
    topButton.classList.toggle('is-visible',scrollY>420);topButton.tabIndex=scrollY>420?0:-1;
    if(navigationLock)return;
    const line=header.getBoundingClientRect().bottom+95;
    let candidates=[];let nearest=-Infinity;
    sectionEntries.forEach(entry=>{const y=entry.node.getBoundingClientRect().top;if(y<=line && y>nearest+3){nearest=y;candidates=[entry];}else if(y<=line&&Math.abs(y-nearest)<=3)candidates.push(entry);});
    const chosen=candidates.find(entry=>entry.id===activeId)||candidates[0]||sectionEntries[0];if(chosen)markNavigation(chosen.id);
  }
  function scheduleScroll(){if(!scrollFrame)scrollFrame=requestAnimationFrame(readScroll);}
  function stopScroll(){scrollToken++;navigationLock=null;scheduleScroll();}
  function moveTo(id, updateHistory=true){
    const entry=sectionEntries.find(item=>item.id===id);if(!entry)return;
    const top=id==='overview'?0:Math.max(0,entry.node.getBoundingClientRect().top+scrollY-header.offsetHeight-22);
    const start=scrollY;const distance=top-start;const token=++scrollToken;navigationLock=id;markNavigation(id);hideTooltip();
    if(updateHistory)history.pushState(null,'','#'+id);
    if(reduceMotion.matches||Math.abs(distance)<2){window.scrollTo(0,top);navigationLock=null;scheduleScroll();return;}
    const duration=Math.min(680,Math.max(380,Math.abs(distance)*.22));const began=performance.now();
    function step(now){if(token!==scrollToken)return;const t=Math.min(1,(now-began)/duration);const eased=1-Math.pow(1-t,3);window.scrollTo(0,start+distance*eased);if(t<1)requestAnimationFrame(step);else{navigationLock=null;scheduleScroll();}}
    requestAnimationFrame(step);
  }
  navLinks.forEach(link=>link.addEventListener('click',event=>{if(event.button===0&&!event.metaKey&&!event.ctrlKey){event.preventDefault();moveTo(link.hash.slice(1));}}));
  $('.brand').addEventListener('click',event=>{event.preventDefault();moveTo('overview');});topButton.addEventListener('click',()=>moveTo('overview'));
  window.addEventListener('scroll',scheduleScroll,{passive:true});window.addEventListener('resize',scheduleScroll);
  window.addEventListener('wheel',stopScroll,{passive:true});window.addEventListener('touchstart',stopScroll,{passive:true});
  window.addEventListener('keydown',event=>{if(['PageDown','PageUp','Home','End','ArrowDown','ArrowUp'].includes(event.key)&&!event.target.closest('input,select,textarea'))stopScroll();});
  window.addEventListener('popstate',()=>moveTo(location.hash.slice(1)||'overview',false));
  const revealNodes=$$('.activity-panel,.details-grid>.panel').filter(node=>node.getBoundingClientRect().top>innerHeight-30);
  if(!reduceMotion.matches && 'IntersectionObserver' in window){
    const observer=new IntersectionObserver(entries=>entries.forEach(entry=>{if(entry.isIntersecting){entry.target.classList.add('is-revealed');observer.unobserve(entry.target);}}),{threshold:.05,rootMargin:'0px 0px 40px 0px'});
    revealNodes.forEach(node=>{node.classList.add('scroll-pending');observer.observe(node);});
    document.addEventListener('focusin',event=>{const panel=event.target.closest('.scroll-pending');if(panel){panel.classList.add('is-revealed');observer.unobserve(panel);}});
  }
  if(location.hash)markNavigation(location.hash.slice(1));else markNavigation('overview');scheduleScroll();
  const replayButton=$('#replay-chart');let replayTimer;
  function replay(){
    if(reduceMotion.matches)return;
    clearTimeout(replayTimer);
    const sections=[trend,$('#status')];sections.forEach(section=>section.classList.remove('is-replaying'));
    void trend.offsetHeight;sections.forEach(section=>section.classList.add('is-replaying'));
    replayTimer=setTimeout(()=>sections.forEach(section=>section.classList.remove('is-replaying')),800);
  }
  function motionPreference(){root.classList.toggle('motion-enabled',!reduceMotion.matches);replayButton.disabled=reduceMotion.matches||!hits.length;replayButton.setAttribute('aria-label',reduceMotion.matches?'系统已启用减少动态效果':'重播图表展示动画');if(reduceMotion.matches){$$('.scroll-pending').forEach(node=>node.classList.add('is-revealed'));$$('.is-replaying,.is-entering').forEach(node=>node.classList.remove('is-replaying','is-entering'));}}
  reduceMotion.addEventListener('change',motionPreference);motionPreference();
  replayButton.addEventListener('click',replay);
  if(!reduceMotion.matches){$('main').classList.add('is-entering');setTimeout(()=>$('main').classList.remove('is-entering'),500);replay();}
})();
</script>
</body></html>
LOGOPS_INTERACTIONS
}
