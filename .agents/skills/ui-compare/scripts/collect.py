#!/usr/bin/env python3
"""Collect a screen catalog and its thumbnails from a local Struis-compatible preview."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
from urllib.request import urlopen
from gallery import identifier, local


def collect(source, root, name):
    source=local(source).rstrip("/")
    with urlopen(source+"/screens", timeout=8) as response:
        rows=json.load(response)
    if not isinstance(rows,list) or not rows:
        raise ValueError("画面定義を取得できませんでした")
    devices={"phone":dict(label="iPhone",width=402,height=874),
             "pad":dict(label="iPad",width=820,height=1180)}
    screens=[]
    requests=[]
    for row in rows:
        k=identifier(row["key"])
        views={}
        for d in devices:
            if row["only"] not in (None,d):
                continue
            dest=Path(d)/(k+".jpg")
            views[d]={"image":str(dest)}
            if d in row["images"]:
                requests.append((f"/{d}/{k}",dest))
        if not views:
            raise ValueError(k)
        screens.append(dict(key=k,group=row["group"],title=row["title"],views=views))
    root.mkdir(parents=True,exist_ok=False)

    def save(item):
        route,dest=item
        with urlopen(source+route,timeout=10) as r:
            data=r.read()
        if not (data.startswith(b"\xff\xd8") and data.endswith(b"\xff\xd9")):
            raise ValueError(route)
        (root/dest).parent.mkdir(exist_ok=True)
        (root/dest).write_bytes(data)

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(save,requests))
    spec=dict(name=name,devices=devices,screens=screens,bridge=source)
    manifest=root/"gallery.json"
    manifest.write_text(json.dumps(spec,ensure_ascii=False,indent=2)+"\n")
    count=sum(len(s["views"]) for s in screens)
    print(manifest)
    print(len(screens),"screens,",len(requests),"/",count,"images")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path,help="新しく作るディレクトリ")
    p.add_argument("--source",default="http://localhost:3324")
    p.add_argument("--name",default="Struis")
    args=p.parse_args()
    collect(args.source,args.output,args.name)
