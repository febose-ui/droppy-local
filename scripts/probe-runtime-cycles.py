#!/usr/bin/env python3
"""Open/close, page-switch and Basket cycle cost plus memory probe.

Runs the real isolated offscreen app through RuntimeEnergyProbe actions only.
One process performs warm-up cycles, then 100 measured cycles per surface while
validation events supply commit times and a tiny proc_pid_rusage helper samples
memory/CPU counters. No input devices or real user state are touched.
"""
import argparse, importlib.util, json, os, statistics, subprocess, tempfile, time
from datetime import datetime
from pathlib import Path

spec = importlib.util.spec_from_file_location("runtime_probe", Path(__file__).with_name("probe-runtime-energy.py"))
rt = importlib.util.module_from_spec(spec); spec.loader.exec_module(rt)

METRIC_C = r'''
#include <libproc.h>
#include <sys/resource.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc,char**argv){if(argc!=2)return 2;struct rusage_info_v4 r;if(proc_pid_rusage(atoi(argv[1]),RUSAGE_INFO_V4,(rusage_info_t*)&r))return 1;printf("%.6f %.6f %.6f %llu %llu %llu\n",r.ri_phys_footprint/1048576.0,r.ri_resident_size/1048576.0,(r.ri_user_time+r.ri_system_time)/1e9,(unsigned long long)r.ri_interrupt_wkups,(unsigned long long)r.ri_pkg_idle_wkups,(unsigned long long)r.ri_billed_energy);return 0;}
'''

def compile_metric(workdir):
    src=os.path.join(workdir,'metric.c'); exe=os.path.join(workdir,'metric')
    open(src,'w').write(METRIC_C)
    subprocess.run(['clang','-O2',src,'-o',exe],check=True)
    return exe

def process_counts(pid):
    counts={'threads':None,'file_descriptors':None}
    try:
        rows=subprocess.check_output(['ps','-M','-p',str(pid)],text=True,stderr=subprocess.DEVNULL).splitlines()
        counts['threads']=max(0,len(rows)-1)
    except (subprocess.CalledProcessError,FileNotFoundError):
        pass
    try:
        rows=subprocess.check_output(['lsof','-nP','-p',str(pid)],text=True,stderr=subprocess.DEVNULL).splitlines()
        counts['file_descriptors']=max(0,len(rows)-1)
    except (subprocess.CalledProcessError,FileNotFoundError):
        pass
    return counts

def metric(exe,pid):
    out=subprocess.check_output([exe,str(pid)],text=True).split()
    row=dict(footprint_mib=float(out[0]),resident_mib=float(out[1]),cpu_time_s=float(out[2]),interrupt_wakeups=int(out[3]),package_idle_wakeups=int(out[4]),billed_energy=int(out[5]))
    row.update(process_counts(pid))
    return row

WINDOW_PAIRS=[
    ('settings','settings-open','settings-close'),
    ('intro','intro-open','intro-close'),
    ('whatsnew','whatsnew-open','whatsnew-close'),
    ('lock','lock-open','lock-close'),
    ('transform','transform-open','transform-close'),
    ('floating','floating-open','floating-close'),
    ('launcher','launcher-open','launcher-close'),
    ('command','command-open','command-close'),
]

def selected_window_pairs(selection):
    wanted={part.strip() for part in selection.split(',') if part.strip()}
    if not wanted or 'all' in wanted: return WINDOW_PAIRS
    pairs=[pair for pair in WINDOW_PAIRS if pair[0] in wanted]
    unknown=wanted-{pair[0] for pair in WINDOW_PAIRS}
    if unknown: raise ValueError('unknown window surface(s): '+','.join(sorted(unknown)))
    return pairs

def cycle_windows(root,events_path,poster,pairs,present_delay,dismiss_delay):
    for _name,open_action,close_action in pairs:
        rt.send_action(root,events_path,poster,open_action)
        if present_delay: time.sleep(present_delay)
        rt.send_action(root,events_path,poster,close_action)
        if dismiss_delay: time.sleep(dismiss_delay)

def events_at(path): return rt.read_events(path)
def count(events,name,**fields): return rt.event_count(events,name,**fields)

def wait_count(path,name,before,timeout=3,**fields):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        ev=events_at(path)
        if count(ev,name,**fields)>before: return ev
        time.sleep(.01)
    raise TimeoutError(name+str(fields))

def pair_latency(events, action, commit):
    aa=[e for e in events if e.get('event')=='runtime-perf-action' and e.get('fields',{}).get('action')==action]
    cc=[e for e in events if e.get('event')==commit]
    if not aa or not cc: return None
    a=aa[-1]['time']
    after=[e['time'] for e in cc if e['time']>=a]
    return round((after[0]-a)*1000,3) if after else None

def cycle_probe(args):
    workdir=tempfile.mkdtemp(prefix='swarm-perf-energy-cycles-',dir='/tmp')
    poster=os.path.join(workdir,'poster')
    subprocess.run(['clang','-O2','scripts/probe-open-latency-post.c','-o',poster],check=True)
    meter=compile_metric(workdir)
    exe=args.executable or os.path.join('.build',args.config,'DroppyApp')
    artifact={'generated':datetime.now().astimezone().isoformat(timespec='seconds'),'git':subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),'cycles':args.cycles,'config':args.config,'scope':'fresh isolated offscreen process per repetition; RuntimeEnergyProbe file+Darwin actions only; memory from read-only proc_pid_rusage','repetitions':[],'workdir':workdir,'load_average_start':rt.load_average()}
    rt.write_json(args.out,artifact)
    for rep in range(1,args.repetitions+1):
        root=rt.fresh_review_root(); proc,events_path=rt.launch_app(exe,root)
        try:
            rt.wait_ready(proc,root); time.sleep(2)
            # Warm first-use caches before the measured endpoint.
            for _ in range(args.warmup):
                rt.send_action(root,events_path,poster,'page:agents'); time.sleep(.12)
                rt.send_action(root,events_path,poster,'collapse'); time.sleep(.45)
            start=metric(meter,proc.pid)
            open_lat=[]; close_lat=[]; checkpoints={}
            for i in range(args.cycles):
                ev=events_at(events_path); bc=count(ev,'island-open-committed')
                rt.send_action(root,events_path,poster,'page:agents')
                ev=wait_count(events_path,'island-open-committed',bc)
                x=pair_latency(ev,'page:agents','island-open-committed')
                if x is not None: open_lat.append(x)
                ev=events_at(events_path); bc=count(ev,'island-close-committed')
                rt.send_action(root,events_path,poster,'collapse')
                ev=wait_count(events_path,'island-close-committed',bc)
                x=pair_latency(ev,'collapse','island-close-committed')
                if x is not None: close_lat.append(x)
                if (i+1)%100==0: checkpoints['open_close_'+str(i+1)]=metric(meter,proc.pid)
            after_open=metric(meter,proc.pid)
            switch_lat=[]
            # Keep the island open and alternate two ordinary pages. Seed with
            # Files because the opening page is Today/Schedule; a same-tab seed
            # produces no commit by design.
            ev=events_at(events_path); bc=count(ev,'page-switch-committed',tab='files')
            rt.send_action(root,events_path,poster,'page:files')
            wait_count(events_path,'page-switch-committed',bc,tab='files')
            for i in range(args.cycles):
                tab='today' if i%2==0 else 'files'; action='page:'+tab
                ev=events_at(events_path); bc=count(ev,'page-switch-committed',tab=tab)
                rt.send_action(root,events_path,poster,action)
                ev=wait_count(events_path,'page-switch-committed',bc,tab=tab)
                x=pair_latency(ev,action,'page-switch-committed')
                if x is not None: switch_lat.append(x)
                if (i+1)%100==0: checkpoints['page_switch_'+str(i+1)]=metric(meter,proc.pid)
            after_pages=metric(meter,proc.pid)
            rt.send_action(root,events_path,poster,'collapse'); time.sleep(.5)
            # Basket panels/frameworks are warmed through their own first
            # hundred before the measured hundred. This keeps first-use cache
            # cost out of the leak verdict; the measured loop is the second hundred.
            for _ in range(args.basket_warmup):
                rt.send_action(root,events_path,poster,'basket'); time.sleep(args.basket_present_delay)
                rt.send_action(root,events_path,poster,'basket-close'); time.sleep(args.basket_dismiss_delay)
            time.sleep(args.window_settle)
            basket_start=metric(meter,proc.pid)
            t0=time.monotonic()
            for i in range(args.cycles):
                rt.send_action(root,events_path,poster,'basket'); time.sleep(args.basket_present_delay)
                rt.send_action(root,events_path,poster,'basket-close'); time.sleep(args.basket_dismiss_delay)
                if (i+1)%100==0: checkpoints['basket_'+str(i+1)]=metric(meter,proc.pid)
            time.sleep(args.window_settle)
            basket_wall=time.monotonic()-t0
            basket_end=metric(meter,proc.pid)
            # The first hundred window cycles are warm-up; the measured hundred
            # is therefore the second hundred required by R6.4. Windows are
            # ordered behind everything at negative offscreen coordinates through
            # the isolated-only runtime actions, never made key or visible.
            window_start=window_end=None
            if args.window_cycles:
                pairs=selected_window_pairs(args.window_surfaces)
                for i in range(args.window_warmup):
                    cycle_windows(root,events_path,poster,pairs,args.window_present_delay,args.window_dismiss_delay)
                time.sleep(args.window_settle)
                window_start=metric(meter,proc.pid)
                for i in range(args.window_cycles):
                    cycle_windows(root,events_path,poster,pairs,args.window_present_delay,args.window_dismiss_delay)
                    if (i+1)%100==0: checkpoints['windows_'+str(i+1)]=metric(meter,proc.pid)
                time.sleep(args.window_settle)
                window_end=metric(meter,proc.pid)
            end=window_end or metric(meter,proc.pid)
            def med(xs): return round(statistics.median(xs),3) if xs else None
            row={'repetition':rep,'start':start,'after_open_close':after_open,'after_page_switches':after_pages,'end':end,'open_latency_ms_median':med(open_lat),'close_latency_ms_median':med(close_lat),'page_switch_latency_ms_median':med(switch_lat),'open_close_count':len(open_lat),'page_switch_count':len(switch_lat),'open_close_footprint_delta_mib':round(after_open['footprint_mib']-start['footprint_mib'],3),'page_switch_footprint_delta_mib':round(after_pages['footprint_mib']-after_open['footprint_mib'],3),'basket_start':basket_start,'basket_end':basket_end,'basket_warmup_cycles':args.basket_warmup,'basket_footprint_delta_mib':round(basket_end['footprint_mib']-basket_start['footprint_mib'],3),'basket_resident_delta_mib':round(basket_end['resident_mib']-basket_start['resident_mib'],3),'basket_thread_delta':((basket_end['threads']-basket_start['threads']) if basket_start['threads'] is not None and basket_end['threads'] is not None else None),'basket_fd_delta':((basket_end['file_descriptors']-basket_start['file_descriptors']) if basket_start['file_descriptors'] is not None and basket_end['file_descriptors'] is not None else None),'total_footprint_delta_mib':round(end['footprint_mib']-start['footprint_mib'],3),'basket_wall_s':round(basket_wall,3),'window_start':window_start,'window_end':window_end,'window_cycles':args.window_cycles,'window_warmup_cycles':args.window_warmup,'window_footprint_delta_mib':(round(window_end['footprint_mib']-window_start['footprint_mib'],3) if window_start and window_end else None),'window_resident_delta_mib':(round(window_end['resident_mib']-window_start['resident_mib'],3) if window_start and window_end else None),'window_thread_delta':((window_end['threads']-window_start['threads']) if window_start and window_end and window_start['threads'] is not None and window_end['threads'] is not None else None),'window_fd_delta':((window_end['file_descriptors']-window_start['file_descriptors']) if window_start and window_end and window_start['file_descriptors'] is not None and window_end['file_descriptors'] is not None else None),'latencies':{'open_ms':open_lat,'close_ms':close_lat,'page_ms':switch_lat},'checkpoints':checkpoints}
            artifact['repetitions'].append(row); rt.write_json(args.out,artifact)
            print('rep',rep,'open',row['open_latency_ms_median'],'close',row['close_latency_ms_median'],'page',row['page_switch_latency_ms_median'],'footprint delta',row['total_footprint_delta_mib'],'windows',row['window_footprint_delta_mib'],row['window_thread_delta'],row['window_fd_delta'],flush=True)
        finally: rt.stop_process(proc)
    artifact['load_average_end']=rt.load_average(); artifact['finished']=datetime.now().astimezone().isoformat(timespec='seconds'); rt.write_json(args.out,artifact)
    print(args.out)

def main():
    p=argparse.ArgumentParser(); p.add_argument('--config',default='release',choices=['release','debug']); p.add_argument('--executable'); p.add_argument('--cycles',type=int,default=100); p.add_argument('--repetitions',type=int,default=3); p.add_argument('--warmup',type=int,default=5); p.add_argument('--basket-present-delay',type=float,default=.32); p.add_argument('--basket-dismiss-delay',type=float,default=.10); p.add_argument('--basket-warmup',type=int,default=100); p.add_argument('--window-cycles',type=int,default=100); p.add_argument('--window-warmup',type=int,default=100); p.add_argument('--window-present-delay',type=float,default=.01); p.add_argument('--window-dismiss-delay',type=float,default=.005); p.add_argument('--window-settle',type=float,default=5.0); p.add_argument('--window-surfaces',default='all'); p.add_argument('--out',default='docs/measurements/runtime-cycles-'+datetime.now().strftime('%Y%m%d-%H%M%S')+'.json')
    cycle_probe(p.parse_args())
if __name__=='__main__': main()
