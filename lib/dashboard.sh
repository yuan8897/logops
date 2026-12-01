#!/usr/bin/env bash
# Source-only CSV-to-HTML renderer. No JavaScript or online assets are needed.
render_dashboard() {
    awk '
    function escape(s) {
        gsub(/&/,"\\&amp;",s); gsub(/</,"\\&lt;",s); gsub(/>/,"\\&gt;",s)
        gsub(/"/,"\\&quot;",s); return s
    }
    function csv(line, f, i,n,c,q,nextc) {
        n=1; q=0; f[n]=""
        for(i=1;i<=length(line);i++) {
            c=substr(line,i,1); nextc=substr(line,i+1,1)
            if(c=="\"") { if(q && nextc=="\"") {f[n]=f[n] "\"";i++} else q=!q }
            else if(c=="," && !q) {n++;f[n]=""} else f[n]=f[n] c
        }
        return n
    }
    NR==1 {next}
    {
        sub(/\r$/,""); if(csv($0,f)!=3 || f[3] !~ /^[0-9]+$/) exit 1
        c=f[1]; k=f[2]; v=f[3]+0
        if(c=="total") total=v
        else if(c=="unique_ip") ips=v
        else if(c=="total_5xx") errors=v
        else if(c=="top_url") top=top "<tr><td><code>" escape(k) "</code></td><td>" v "</td></tr>"
        else if(c=="status") codes=codes "<tr><td>" escape(k) "</td><td>" v "</td></tr>"
        else if(c=="error_5xx") details=details "<tr><td><code>" escape(k) "</code></td><td>" v "</td></tr>"
        else if(c=="hour") {hours[++n]=k;counts[n]=v;if(v>max)max=v}
    }
    END {
        print "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Logops · 访问报告</title>"
        print "<style>:root{color-scheme:light;--ink:#17324d;--paper:#f8fafc;--blue:#2365bd;--line:#d9e2ed;--muted:#52677d;--error:#b33345}*{box-sizing:border-box}body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.65 system-ui,sans-serif}main{max-width:1080px;margin:auto;padding:32px 24px 64px}header{display:flex;gap:24px;align-items:center;justify-content:space-between;border-bottom:3px solid var(--ink);padding-bottom:18px}h1{font-size:32px;margin:0;letter-spacing:-1px}h2{font-size:21px;margin:0 0 18px}p{color:var(--muted)}a{color:var(--blue);text-underline-offset:4px}a:focus-visible{outline:3px solid var(--blue);outline-offset:5px}.summary{display:grid;grid-template-columns:2fr 1fr 1fr;border-bottom:1px solid var(--line);margin:28px 0 36px}.metric{padding:12px 24px 24px 0}.metric strong{display:block;font-size:42px;font-variant-numeric:tabular-nums;font-weight:650;line-height:1.25}.metric small{font-size:15px;color:var(--muted)}.metric:last-child strong{color:var(--error)}.grid{display:grid;grid-template-columns:1.4fr 1fr;gap:42px}section{margin:0 0 40px}table{width:100%;border-collapse:collapse}th,td{text-align:left;padding:10px 0;border-bottom:1px solid var(--line);vertical-align:top}td:last-child,th:last-child{text-align:right;padding-left:15px;font-variant-numeric:tabular-nums}code{font-family:ui-monospace,monospace;font-size:13px;overflow-wrap:anywhere}.hour{display:grid;grid-template-columns:minmax(190px,1fr) 2fr 65px;gap:12px;align-items:center;margin:9px 0;font-size:13px}.bar{height:13px;background:#e1e9f4}.bar i{height:100%;display:block;background:var(--blue)}footer{border-top:1px solid var(--line);padding-top:20px;color:var(--muted);font-size:14px}@media(max-width:650px){main{padding:22px 16px}.grid{display:block}header{display:block}header nav{margin-top:12px}.metric strong{font-size:29px}.summary{grid-template-columns:1fr 1fr 1fr}.hour{grid-template-columns:1fr;gap:3px}.hour b{display:none}}@media(prefers-reduced-motion:reduce){*{scroll-behavior:auto}}</style></head><body><main>"
        print "<header><h1>课程网站访问报告</h1><nav><a href=\"report.md\">Markdown报告</a>　<a href=\"summary.csv\">CSV数据</a></nav></header>"
        printf "<div class=\"summary\"><div class=\"metric\"><strong>%d</strong><small>总请求数</small></div><div class=\"metric\"><strong>%d</strong><small>独立IP</small></div><div class=\"metric\"><strong>%d</strong><small>5xx错误</small></div></div>\n",total,ips,errors
        print "<div class=\"grid\"><section><h2>访问最多的页面</h2><table><tr><th>URL</th><th>请求数</th></tr>" top "</table></section><section><h2>状态码分布</h2><table><tr><th>状态码</th><th>请求数</th></tr>" codes "</table></section></div>"
        print "<section><h2>按小时访问趋势</h2>"
        for(i=1;i<=n;i++) printf "<div class=\"hour\"><span>%s</span><div class=\"bar\"><i style=\"width:%.2f%%\"></i></div><b>%d</b></div>\n",escape(hours[i]),(max ? 100*counts[i]/max : 0),counts[i]
        print "</section><section><h2>5xx错误明细</h2><table><tr><th>状态码与URL</th><th>请求数</th></tr>" details "</table></section><footer>数据来源：summary.csv。完整URL保留查询串，小时保留原日志日期与时区。</footer></main></body></html>"
    }' "$1" > "$2"
}
