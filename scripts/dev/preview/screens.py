"""各場面を同じ引数で撮影・再開する。外部から任意の起動引数は受け取らない。"""
import json
import os
import subprocess
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CACHE = Path(os.environ.get('STRUIS_PREVIEW_CACHE', Path.home() / 'Library/Caches/StruisPreview'))
BUNDLE = 'com.digiloglab.strius'
DEVICES = {'phone':'Struis Preview Phone','pad':'Struis Preview Pad'}
SCENES = {}

def add(group, key, title, flags='', only=None, **env):
    if key in SCENES:
        raise ValueError(key)
    SCENES[key] = dict(group=group, title=title, flags=flags.split(), only=only, env=env)

group = '初回設定'
for key, title in [('grade','学年を選ぶ'),('birthdate','生年月日'),('terms','利用規約'),('consent','写真の取り扱い'),('guardian','保護者の同意'),
                   ('trial','お試しの問題'),('grading','お試しの採点中'),('result','お試しの結果'),('wrongTrial','お試しの誤答'),('trialDone','3問の振り返り'),
                   ('trialSource','大学の授業を選ぶ'),('trialFields','分野を選ぶ'),('trialMaking','問題を作成中'),('paywall','プランを選ぶ'),
                   ('intent','学習の目的'),('unit','学習範囲'),('untilTest','試験までの期間'),('pages','問題のページ'),('weak','苦手な単元'),
                   ('capture','教材を撮る'),('reading','教材を読み取り中'),('readResult','読み取った範囲'),('universityChoices','授業と期限'),
                   ('topic','大学の科目'),('material','授業の資料'),('goal','学習の目標'),('planWait','計画を作成中'),('plan','学習計画'),
                   ('weakPlan','苦手な単元の計画'),('unsurePlan','おまかせの計画'),('uniPlan','大学の学習計画'),
                   ('check','確認の1問'),('checkGrading','確認の採点中'),('checkResult','確認の結果'),('notify','通知の時間'),('unsupported','非対応の端末')]:
    step = {'wrongTrial':'result','weakPlan':'plan','unsurePlan':'plan','uniPlan':'plan'}.get(key,key)
    env = dict(ONBOARDING_START=step, AGE_RANGE='adult')
    if key in ['trialSource','trialFields','trialMaking','topic','material','goal','uniPlan','universityChoices']:
        env.update(ONBOARDING_GRADE='大学生・それ以外', ONBOARDING_ROUTE='university')
    if key in ['trialMaking','reading','grading','checkGrading','planWait']: env.update(MOCK_TURN_DELAY_MS='12000')
    if key.startswith('check'): env.update(ONBOARDING_CHECK='2,3')
    if key=='guardian': env.update(AGE_RANGE='under16')
    if key=='terms': env.update(AGE_RANGE='under18')
    if key=='weakPlan': env.update(ONBOARDING_ROUTE='weak')
    if key=='unsurePlan': env.update(ONBOARDING_ROUTE='unsure')
    if key=='wrongTrial': env.update(MOCK_TIMELINE_WRONG='1')
    if key in ('grading','result','wrongTrial'): env.update(TRIAL_USED='1')
    if key=='trialDone': env.update(TRIAL_USED='3')
    if key=='unsupported': env.update(CLAUDE_AVAILABLE='0')
    if key == 'intent': group = '学習計画'
    add('初回設定' if key == 'unsupported' else group, 'on-'+key, title, '-workbook-empty -reset-onboarding', **env)

add('初回設定','signIn','ログイン')
add('初回設定','restoring','ログイン状態を確認中')
add('初回設定','on-reconsent','規約への再同意','-reconsent-legacy')
for k,t in [('first','1問目'),('second','2問目'),('third','3問目'),('fourth','4問目'),('fifth','5問目'),('later','あとで解く'),('shoot','ページを撮る')]:
    add('タイムライン', k, t, only=None if k=='first' else 'phone')
add('タイムライン','review-problem','復習',PREVIEW_SCREEN='goal',REVIEW_ENTRY='problem')
add('タイムライン','scope','解く範囲','-timeline-scope-demo')
add('タイムライン','ask','問題について質問')
add('タイムライン','explain','解説を読む')
add('タイムライン','howto','やり方の確認')
add('タイムライン','shortcut','解き方のステップ','-timeline-shortcut-demo')
add('タイムライン','warmup','ウォームアップ','-timeline-warmup-demo')
add('タイムライン','returning','3週間ぶりの再開','-persona-returning')
add('タイムライン','guide','単元がないとき','-workbook-empty')
add('タイムライン','stop','学習の区切り')
add('タイムライン','finished','今日の学習を終了')
add('採点と解説','grading','採点中',MOCK_GRADING_PROGRESS='手元での確認が終わりました',MOCK_GRADING_HOLD_MS='7000')
add('採点と解説','retry','撮り直し',only='phone',MOCK_PAGE_UNREADABLE='1')
for k,t in [('results','ページの結果'),('correct','正解'),('wrong','不正解'),('partial','途中式に誤り'),('dispute','判定に納得できない'),('longResult','長い講評'),('next','次のページ')]:
    add('採点と解説',k,t,only='phone' if k in ['results','partial','next'] else None)
for k,t in [('goal','スキルの達成'),('intro','次のスキルの予告')]:
    add('採点と解説',k,t, MOCK_TIMELINE_SEED_MARKS='quad.vertex_form:oxoo',MOCK_TIMELINE_GRADED_SKILL='quad.vertex_form')
add('採点と解説','review-goal','復習の予告',PREVIEW_SCREEN='goal')
add('採点と解説','settled','スキルの定着',GOAL_PREVIEW='settled')

add('単元と演習', 'units', '単元一覧', START_SCREEN='units')
add('単元と演習', 'heavy', '12単元・400問の記録', '-persona-heavy', START_SCREEN='units')
add('単元と演習', 'empty', '単元の作成前', '-workbook-empty', START_SCREEN='units')
add('単元と演習', 'create', '単元を作る', START_SCREEN='units')
add('単元と演習', 'university', '大学の単元を作る', START_SCREEN='units', UNIT_CREATION_GRADE='大学生・それ以外')
add('単元と演習', 'cost', '作成前の利用枠の確認', START_SCREEN='units', PLAN='light', UNIT_COST_NOTICE='1')
add('単元と演習', 'unit', '単元の詳細', START_SCREEN='units')
add('単元と演習', 'summary', '要点', '-workbook-model-stage', START_SCREEN='units')
add('単元と演習', 'example', '例題', '-workbook-example-stage', START_SCREEN='units')
add('単元と演習', 'practice', '演習', '-workbook-practice-ready', START_SCREEN='units')
add('単元と演習', 'set', '演習の5問', '-workbook-practice-ready', START_SCREEN='units')
add('単元と演習', 'count', '演習の問題数', '-workbook-practice-ready', START_SCREEN='units')
add('単元と演習', 'problem', '問題の詳細', '-workbook-practice-ready', START_SCREEN='units')
add('単元と演習', 'long', '40往復の会話', '-workbook-model-stage -workbook-long-chat', START_SCREEN='units')
add('単元と演習', 'mathChat', '数式を含む会話', '-screens-fixture -workbook-model-stage', START_SCREEN='units')
add('単元と演習', 'recent', '最近の答案', '-texture-demo', START_SCREEN='units')
add('単元と演習', 'camera', '答案の撮影', START_SCREEN='units')
add('単元と演習', 'papers', '撮った答案の確認', START_SCREEN='units')
add('単元と演習', 'triage', '答案の整理', '-screens-fixture', START_SCREEN='units')
add('単元と演習', 'capture', '答案の判定', '-texture-demo', START_SCREEN='units')
add('質問', 'chat', '新しい質問', START_SCREEN='units')
add('質問', 'history', '質問履歴', START_SCREEN='units')
add('質問', 'conversation', '前回の会話', START_SCREEN='units')
add('質問', 'export', '会話の書き出し', START_SCREEN='units')
add('設定', 'settings', '設定', START_SCREEN='units')
add('設定', 'icloud', 'iCloud 同期', START_SCREEN='units')
add('設定', 'records', '学習記録', START_SCREEN='units')
add('設定', 'developer', '開発者向け', START_SCREEN='units')
add('設定', 'account', 'アカウント', START_SCREEN='units')
add('設定', 'files', 'ファイル', START_SCREEN='units')
add('設定', 'model', 'AIモデル', START_SCREEN='units')
add('設定','usage','利用枠',START_SCREEN='usage',USAGE_PERCENT='42',PLAN='light')
add('設定','limit','利用上限',START_SCREEN='limit',USAGE_PERCENT='100',PLAN='light')
for flag,title in [('progress','進み具合'),('offline-drill','オフライン反復'),('problem-catalog','問題集')]:
    add('試作',flag,title,f'-{flag}-lab')

def sim(*args, env=None):
    return subprocess.run(['xcrun','simctl',*args],env=env,check=True,capture_output=True,text=True,timeout=55).stdout.strip()

def devices():
    available=json.loads(sim('list','devices','available','-j'))['devices']
    result = {}
    for key, name in DEVICES.items():
        matches = [d['udid'] for group in available.values() for d in group
                   if d['name'] == name and d['state'] == 'Booted']
        if len(matches) != 1:
            raise RuntimeError(f'{name} の起動状態を確認してください')
        result[key] = matches[0]
    return result

def launch(device,udid,key,token=None):
    item=SCENES[key]
    if item['only'] not in [None,device]: raise ValueError(key)
    env=dict(PREVIEW_SCREEN=key,LEDGER='memory',IOS_USE_FIXTURES='1',DEVICE_TURNS='mock',DEVICE_RUNTIME='0',ICLOUD_SYNC='off',GUARDIAN_CONSENT_STORE='ok',AGE_RANGE='adult',MOCK_TURN_DELAY_MS='130')
    env.update(item['env'])
    walkthrough = os.environ.get('STRUIS_REVIEW_INTRO') == '1' and key in ('first','second','third','fourth','fifth')
    if (device=='phone' and walkthrough) or key in ('review-goal','review-problem'):
        env.update(REVIEW_INTRO='1',MOCK_TIMELINE_SEED_MARKS='quad.vertex_form:oxoo',
                   MOCK_TIMELINE_GRADED_SKILL='quad.vertex_form',MOCK_TIMELINE_PAGE_GRADES='correct,correct,wrong,partial,correct')
    if key=='on-reconsent': env.pop('AGE_RANGE')
    if token: env.update(PREVIEW_CAPTURE=token)
    if device=='phone' and key in ['results','correct','wrong','partial','dispute']:
        env.update(MOCK_TIMELINE_PAGE_GRADES='correct,correct,wrong,partial,correct')
    elif key in ['wrong','longResult','dispute']:
        env.update(MOCK_TIMELINE_WRONG='1',MOCK_TIMELINE_LONG_COMMENT='1' if key=='longResult' else '0')
    flags=[] if key.startswith('on-') else ['-skip-onboarding']
    sim('launch','--terminate-running-process',udid,BUNDLE,*flags,*item['flags'],
        env={**os.environ,**{'SIMCTL_CHILD_STRUIS_'+k:v for k,v in env.items()}})

def open_scene(device, udid, key, interrupted=lambda: False, *, snapshot=False):
    token=uuid.uuid4().hex
    launch(device,udid,key,token)
    if SCENES[key]['group']=='試作' or key in ['signIn','restoring']:
        if snapshot: time.sleep(5)
    else:
        ready = Path(sim('get_app_container',udid,BUNDLE,'data'))/'tmp/struis-ready'
        deadline = time.monotonic() + 45
        while not (ready.is_file() and ready.read_text()==token):
            if interrupted(): raise InterruptedError()
            if time.monotonic()>deadline: raise TimeoutError(key)
            time.sleep(.15)
        if not snapshot: return
        # 画面遷移・シートのアニメーションが終わってから撮る。
        # 設定の詳細では単元一覧、設定シート、詳細画面の順に遷移する。
        detail = key in ('icloud','records','developer','account','files','model')
        delay = 5.5 if detail else {'goal':7, 'settled':7, 'intro':2.4, 'retry':3.0, 'next':2.0, 'camera':4, 'shoot':4, 'history':3, 'export':3}.get(key,1.65)
        if key=='review-goal': delay=18.5
        end = time.monotonic()+delay
        while time.monotonic()<end:
            if interrupted(): raise InterruptedError()
            time.sleep(.1)


def capture(device, udid, key, interrupted=lambda: False):
    open_scene(device, udid, key, interrupted, snapshot=True)
    dest=CACHE/device
    dest.mkdir(parents=True,exist_ok=True)
    tmp=dest/(key+'.tmp.jpg')
    # 端末の起動画面（白地とステータスバーのみ）を一覧に混ぜない。
    for _ in range(7):
        if interrupted(): raise InterruptedError()
        sim('io',udid,'screenshot','--type=jpeg',str(tmp))
        if key=='restoring' or tmp.stat().st_size > (64000 if device=='phone' else 77000): break
        time.sleep(0.8)
    else: raise RuntimeError('描画を確認できませんでした')
    tmp.replace(dest/(key+'.jpg'))
    print(device,key,flush=True)
