#!/usr/bin/env python3
"""Parameter sweep for LFM2.5-1.2B — finds optimal temperature and tests multi-turn consistency."""
import json, time, urllib.request, subprocess, os, sys

os.environ['no_proxy'] = '127.0.0.1,localhost'
SERVER = '/home/finestcrtn/.local/share/kotoba-llama/llama.cpp/build/bin/llama-server'
MODEL = '/home/finestcrtn/.local/share/kotoba-models/LFM2.5-1.2B-Instruct-Q4_K_M.gguf'
PORT = 8099
REFS_DIR = os.path.expanduser('~/.local/share/com.kotoba.kotoba/references')
RESULTS_DIR = '/tmp/benchmark_results'
os.makedirs(RESULTS_DIR, exist_ok=True)

def build_prompt(mode_name):
    with open(f'{REFS_DIR}/master.md') as f: master = f.read()
    with open(f'{REFS_DIR}/modes/{mode_name}.md') as f: mode = f.read()
    cefr = 'CEFR 1: maximum 10 words per sentence. Simple present/past only. Basic polite forms. No idioms/slang. LANGUAGE MIX: 75% native / 25% target. Target for simple sentences and examples. Native for instructions, explanations, feedback. ROLEPLAY: speak AS the character. One short Japanese line, then brief English prompt. No scene descriptions. No translations. suggested_replies: 2-4 words, in NATIVE (translated).'
    ui = '# User profile\n\n- Level: 1\n- Politeness: formal\n- Target language: Japanese\n- Native language: English\n\n## Learning history (auto)'
    refs = '<available-references>\n- level_0_curriculum (curriculum/l0.md)\n- level_1_curriculum (curriculum/l1.md)\n- cafe_barista (roleplays/cafe_barista.md): A café roleplay scenario\n</available-references>'
    env_b = '<env>\nToday: 2026-09-21\nModel: local</env>'
    fr = 'FINAL OUTPUT: Exactly one JSON object. Start with {. End with }.\nKeys: reply (string), has_correction (bool), user_mistake (string|null), better_phrase (string|null), explanation (string|null), suggested_replies (string[]), progress_topic (string|null), end_of_scene (bool), turn_type (string|null), mode (string|null), proposed_scene (string|null).\nNo Markdown. No text outside JSON. Never skip any key.'
    return f'{master}\n\n<mode:{mode_name}>\n{mode}\n</mode:{mode_name}>\n\n{env_b}\n\n<user-info>\n{ui}\n</user-info>\n\n<cefr>\n{cefr}\n</cefr>\n\n{refs}\n\n{fr}'

SCENARIOS = [
    ('free', 'konnichiwa, genki desu ka?'),
    ('free', 'how do I say nice to meet you?'),
    ('free', '今日は天気がいいね'),
    ('roleplay', 'ロールプレイを始めよう'),
    ('roleplay', 'いいよ！'),
    ('learn', 'て形を教えて'),
    ('learn', 'what does すみません mean?'),
]

def call_llm(system_prompt, user_msg, temp, top_p=0.9, top_k=40, min_p=0.05, repeat_penalty=1.1, max_tokens=256):
    body = json.dumps({
        'model': 'local',
        'messages': [{'role': 'system', 'content': system_prompt}, {'role': 'user', 'content': user_msg}],
        'stream': False, 'max_tokens': max_tokens,
        'temperature': temp, 'top_p': top_p, 'top_k': top_k,
        'min_p': min_p, 'repeat_penalty': repeat_penalty,
    })
    req = urllib.request.Request(f'http://127.0.0.1:{PORT}/v1/chat/completions',
        data=body.encode(), headers={'Content-Type': 'application/json'})
    start = time.time()
    data = json.loads(urllib.request.urlopen(req, timeout=120).read())
    elapsed = (time.time() - start) * 1000
    reply = data['choices'][0]['message']['content']
    u = data.get('usage', {})
    parsed = None
    try:
        si = reply.index('{'); ei = reply.rindex('}') + 1
        parsed = json.loads(reply[si:ei])
    except: pass
    return reply, parsed, elapsed, u.get('prompt_tokens', 0), u.get('completion_tokens', 0)

def start_server():
    subprocess.run(['pkill', '-f', f'llama-server.*{PORT}'], capture_output=True)
    time.sleep(2)
    proc = subprocess.Popen([
        SERVER, '-m', MODEL, '-ngl', '99', '--jinja', '--reasoning', 'off',
        '--alias', 'local', '--host', '127.0.0.1', '--port', str(PORT),
        '--flash-attn', 'on', '-ctk', 'q8_0', '-ctv', 'q8_0',
        '-c', '4096', '-t', '10', '-b', '512'
    ], stdout=open('/tmp/llama_sweep.log', 'w'), stderr=subprocess.STDOUT)
    for i in range(30):
        try:
            resp = urllib.request.urlopen(f'http://127.0.0.1:{PORT}/health', timeout=2)
            if b'ok' in resp.read(): return proc
        except: pass
        time.sleep(1)
    print("ERROR: Server failed"); return None

def sweep_temperature(temp, prompts):
    """Test one temperature value across all scenarios."""
    results = []
    for mode_name, user_msg in SCENARIOS:
        try:
            reply, parsed, elapsed, pt, ct = call_llm(prompts[mode_name], user_msg, temp)
            json_valid = parsed is not None
            has_suggestions = bool(parsed and parsed.get('suggested_replies'))
            results.append({
                'mode': mode_name, 'user_msg': user_msg,
                'time_ms': elapsed, 'json_valid': json_valid,
                'has_suggestions': has_suggestions,
                'reply': parsed.get('reply', '')[:100] if parsed else reply[:100],
                'prompt_tokens': pt, 'completion_tokens': ct,
            })
        except Exception as e:
            results.append({'mode': mode_name, 'user_msg': user_msg, 'error': str(e)})
    return results

def multi_turn_test(temp, prompts):
    """Test a 3-turn roleplay conversation."""
    print(f"\n  Multi-turn test (temp={temp}):")
    messages = []
    turns = [
        ('ロールプレイを始めよう', 'Roleplay entry'),
        ('いいよ！', 'Approve proposal'),
        ('コーヒーをください', 'Order in character'),
    ]
    results = []
    for user_msg, desc in turns:
        # Build conversation history
        system_msg = {'role': 'system', 'content': prompts['roleplay']}
        user_turn = {'role': 'user', 'content': user_msg}
        all_msgs = [system_msg] + messages + [user_turn]
        
        body = json.dumps({
            'model': 'local', 'messages': all_msgs,
            'stream': False, 'max_tokens': 256,
            'temperature': temp, 'top_p': 0.9, 'top_k': 40,
            'min_p': 0.05, 'repeat_penalty': 1.1,
        })
        req = urllib.request.Request(f'http://127.0.0.1:{PORT}/v1/chat/completions',
            data=body.encode(), headers={'Content-Type': 'application/json'})
        start = time.time()
        data = json.loads(urllib.request.urlopen(req, timeout=120).read())
        elapsed = (time.time() - start) * 1000
        reply = data['choices'][0]['message']['content']
        
        parsed = None
        try:
            si = reply.index('{'); ei = reply.rindex('}') + 1
            parsed = json.loads(reply[si:ei])
        except: pass
        
        json_valid = parsed is not None
        has_suggestions = bool(parsed and parsed.get('suggested_replies'))
        
        print(f"    {desc}: {elapsed:.0f}ms | JSON={'✓' if json_valid else '✗'} | suggestions={'✓' if has_suggestions else '✗'}")
        print(f"      reply: {reply[:120]}")
        
        # Add to conversation history
        messages.append(user_turn)
        messages.append({'role': 'assistant', 'content': reply})
        
        results.append({
            'desc': desc, 'time_ms': elapsed,
            'json_valid': json_valid, 'has_suggestions': has_suggestions,
            'reply': reply[:150],
        })
    
    return results

def main():
    print("="*70)
    print("PARAMETER SWEEP: LFM2.5-1.2B")
    print("="*70)
    
    # Start server
    proc = start_server()
    if not proc: return
    print("Server ready\n")
    
    # Build prompts
    prompts = {}
    for mode_name in ['free', 'roleplay', 'learn']:
        prompts[mode_name] = build_prompt(mode_name)
    
    # Temperature sweep
    temps = [0.3, 0.35, 0.4, 0.45, 0.5]
    sweep_results = {}
    
    for temp in temps:
        print(f"\n{'='*50}")
        print(f"TEMPERATURE: {temp}")
        print(f"{'='*50}")
        
        results = sweep_temperature(temp, prompts)
        json_valid = sum(1 for r in results if r.get('json_valid'))
        has_suggestions = sum(1 for r in results if r.get('has_suggestions'))
        avg_time = sum(r.get('time_ms', 0) for r in results if r.get('time_ms', 0) > 0) / max(1, sum(1 for r in results if r.get('time_ms', 0) > 0))
        
        print(f"  JSON valid: {json_valid}/{len(results)}")
        print(f"  Has suggestions: {has_suggestions}/{len(results)}")
        print(f"  Avg time: {avg_time:.0f}ms")
        
        for r in results:
            status = "✓" if r.get('json_valid') else "✗"
            sug = "✓" if r.get('has_suggestions') else "✗"
            print(f"    {status} {r['mode']}: {r.get('time_ms',0):.0f}ms sug={sug} | {r.get('reply','')[:80]}")
        
        sweep_results[temp] = {
            'json_valid': json_valid, 'has_suggestions': has_suggestions,
            'avg_time': avg_time, 'results': results,
        }
    
    # Find best temperature
    best_temp = max(sweep_results.keys(), key=lambda t: (sweep_results[t]['json_valid'], -sweep_results[t]['avg_time']))
    print(f"\n{'='*50}")
    print(f"BEST TEMPERATURE: {best_temp}")
    print(f"  JSON: {sweep_results[best_temp]['json_valid']}/7")
    print(f"  Suggestions: {sweep_results[best_temp]['has_suggestions']}/7")
    print(f"  Time: {sweep_results[best_temp]['avg_time']:.0f}ms")
    
    # Multi-turn test with best temp
    print(f"\n{'='*50}")
    print(f"MULTI-TURN TEST (temp={best_temp})")
    print(f"{'='*50}")
    mt_results = multi_turn_test(best_temp, prompts)
    
    # Save all results
    all_results = {
        'sweep': {str(t): {k: v for k, v in r.items() if k != 'results'} for t, r in sweep_results.items()},
        'best_temp': best_temp,
        'multi_turn': mt_results,
    }
    with open(f'{RESULTS_DIR}/param_sweep.json', 'w') as f:
        json.dump(all_results, f, indent=2, ensure_ascii=False)
    
    proc.terminate()
    proc.wait()
    
    print(f"\nResults saved to {RESULTS_DIR}/param_sweep.json")

if __name__ == '__main__':
    main()
