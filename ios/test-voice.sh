#!/bin/bash
# A made-up song where it's known exactly when every word is said: a voice of the Mac speaks the words one by one, with
# uneven gaps, over drums and chords. The lyrics only get the times of the lines, like most real ones.
set -euo pipefail
mkdir -p /tmp/songs /tmp/say; cd /tmp/say; rm -f *
python3 - <<'P'
import subprocess,random,json,os
random.seed(7)
lines=["Morning paper on the kitchen table","Coffee getting cold beside the window","Nobody told me this **** was heavy","Carry all the boxes up the stairway","Running out of time and out of reason","Sunday never felt so far away from me","Yellow taxi waiting at the corner","Every single light was turning green"]
spoken={"****":"shit"}
t=4.0; truth=[]; lrc=[]; parts=[]; k=0
for n,l in enumerate(lines):
    lrc.append((t+random.uniform(-.12,.12),l))
    words=l.split(); row=[]
    for i,w in enumerate(words):
        f=f"w{k}.aiff"; k+=1
        subprocess.run(["say","-v","Samantha","-r",str(random.choice([150,170,190,210])),"-o",f,spoken.get(w,w)],check=True)
        subprocess.run(["ffmpeg","-v","error","-y","-i",f,"-af","silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse","-ar","44100","-ac","1",f+".wav"],check=True)
        d=float(subprocess.run(["ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",f+".wav"],capture_output=True,text=True).stdout)
        row.append([t,t+d]); parts.append((f+".wav",t)); t+=d+random.choice([.02,.04,.05,.1,.1,.35,.6])
    truth.append(row)
    if n==4:
        # one that isn't in the lyrics
        subprocess.run(["say","-v","Samantha","-o","x.aiff","bullshit"],check=True); subprocess.run(["ffmpeg","-v","error","-y","-i","x.aiff","-af","silenceremove=start_periods=1:start_threshold=-45dB","-ar","44100","-ac","1","x.wav"],check=True)
        t+=.5; parts.append(("x.wav",t)); hidden=t; t+=1.0
    t+=random.uniform(.5,1.1)
end=t+3
cmd=["ffmpeg","-v","error","-y"]
for f,_ in parts: cmd+=["-i",f]
fc="".join(f"[{i}:a]adelay={int(a*1000)}:all=1[d{i}];" for i,(_,a) in enumerate(parts))+"".join(f"[d{i}]" for i in range(len(parts)))+f"amix=inputs={len(parts)}:normalize=0,apad=whole_dur={end},volume=1.3[o]"
subprocess.run(cmd+["-filter_complex",fc,"-map","[o]","-t",str(end),"voice.wav"],check=True)
band=f"aevalsrc='0.5*sin(2*PI*55*t)*exp(-12*mod(t,0.5))+0.16*(random(0)*2-1)*exp(-40*mod(t+0.25,0.5))+0.06*(sin(2*PI*220*t)+sin(2*PI*277*t)+sin(2*PI*330*t))*(0.7+0.3*sin(2*PI*0.5*t))':s=44100:d={end}"
subprocess.run(["ffmpeg","-v","error","-y","-i","voice.wav","-f","lavfi","-i",band,"-filter_complex","[0:a][1:a]amix=inputs=2:normalize=0,volume=0.8,pan=stereo|c0=c0|c1=c0","-c:a","alac","-metadata","title=Spoken","-metadata","artist=Known Times","-metadata","album=Two of Them","/tmp/songs/20 spoken.m4a"],check=True)
subprocess.run(["ffmpeg","-v","error","-y","-i","voice.wav","-c:a","alac","/tmp/songs/test-voice.m4a"],check=True)
subprocess.run(["ffmpeg","-v","error","-y","-i","/tmp/songs/20 spoken.m4a","-af","adelay=2100:all=1,lowpass=f=9000","-c:a","alac","-metadata","title=Spoken","-metadata","artist=Known Times","/tmp/songs/21 spoken.m4a"],check=True)
for name in ("20","21"): open(f"/tmp/songs/{name} spoken.lrc","w").write("".join("[%02d:%05.2f]%s\n"%(a//60,a%60,l) for a,l in lrc))
json.dump({"words":[[x for w in r for x in w] for r in truth],"hidden":hidden},open("/tmp/songs/test-voice.json","w"))
print("spoken:",len(parts),"words,",round(end,1),"s")
P
