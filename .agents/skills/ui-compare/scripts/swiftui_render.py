#!/usr/bin/env python3
"""Run Xcode's RenderPreview for a gallery route. The caller supplies a local, generated project."""
import json
import os
import selectors
import subprocess
import time
from pathlib import Path


class XcodeBridge:
    def __enter__(self):
        self.process = subprocess.Popen(['xcrun','mcpbridge'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL)
        self.sequence = 0
        self.pending = bytearray()
        try:
            self.call('initialize', {'protocolVersion':'2025-03-26','capabilities':{},
                                     'clientInfo':{'name':'Struis Preview','version':'1'}})
            self.call('notifications/initialized', {}, notification=True)
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *args):
        self.process.terminate()
        self.process.wait(timeout=10)

    def call(self, method, params, timeout=30, notification=False):
        self.sequence += 1
        data = dict(jsonrpc='2.0',method=method,params=params)
        if not notification:
            data['id'] = self.sequence
        self.process.stdin.write((json.dumps(data)+'\n').encode())
        self.process.stdin.flush()
        if notification:
            return
        deadline = time.monotonic()+timeout
        with selectors.DefaultSelector() as selector:
            selector.register(self.process.stdout, selectors.EVENT_READ)
            # Inspect every complete message already received before polling the pipe again.
            while True:
                end = self.pending.find(b'\n')
                if end < 0:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0 or not selector.select(timeout=remaining):
                        raise TimeoutError(method)
                    chunk = os.read(self.process.stdout.fileno(), 65536)
                    if not chunk:
                        raise RuntimeError('Xcode bridge closed')
                    self.pending.extend(chunk)
                    continue
                line = self.pending[:end]
                del self.pending[:end+1]
                msg = json.loads(line)
                if msg.get('id') != self.sequence:
                    continue
                if 'error' in msg:
                    raise RuntimeError(msg['error'])
                return msg['result']

    def tool(self, name, **args):
        result = self.call('tools/call', dict(name=name,arguments=args), args.get('timeout',60)+15)
        if result.get('isError') or 'structuredContent' not in result:
            raise RuntimeError(result['content'][0]['text'])
        data = result['structuredContent']
        if data.get('errors'):
            raise RuntimeError(data['errors'])
        return data

    def workspace(self, host):
        project = host/'strius.xcodeproj'
        return self.tool('XcodeOpenWorkspace', path=str(project))['workspaceIdentifier']


def delay(key, scene):
    # Seconds in interactive mode, including the mock submissions, transitions and sheets.
    if key in ('goal','intro','settled'):
        return 10 if key != 'intro' else 7
    if key in ('grading','on-grading','on-trialMaking','on-planWait','on-reading','on-checkGrading'):
        return 3
    if key in ('icloud','records','developer','account','files','model','dispute','next'):
        return 6
    if scene['group']=='採点と解説' or key in ('shoot','camera','history','export','count','conversation'):
        return 5
    if scene['group'] in ('初回設定','学習計画','試作'):
        return 1
    return 3


def render(host,device,key,timeout=100):
    manifest = json.loads((host/'gallery.json').read_text())
    scene = manifest['screens'][key]
    if device not in scene['routes']:
        raise ValueError('Unsupported destination')
    model = 'iPhone 18 Pro'
    with XcodeBridge() as bridge:
        ws = bridge.workspace(host)
        args = dict(workspaceIdentifier=ws, sourceFilePath=scene['tabletPath' if device=='pad' else 'path'],
                    previewDefinitionIndexInFile=scene['index'], preferredRenderDestination=dict(
                        platformName='iOS',deviceModelName=model),
                    displayMode='interactive',snapshotDelay=delay(key,scene),timeout=timeout)
        for attempt in range(4):
            try:
                data = bridge.tool('RenderPreview',**args)
                break
            except RuntimeError as exc:
                if attempt == 3 or 'Waiting for packages to load' not in str(exc):
                    raise
                time.sleep(3)
    if data.get('displayName') != scene['title'] or data['renderedDestination']['deviceModelName'] != model:
        raise ValueError('Unexpected render: '+str(data.get('displayName'))+' '+str(data.get('renderedDestination')))
    return Path(data['snapshot']['path'])
