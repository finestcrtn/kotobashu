#!/usr/bin/env python3
"""Model Benchmark Harness — tests each model one by one on the exact Kotoba prompt.
Usage: python3 tool/model_benchmark.py [model_name]
If no model_name given, tests the first untested model."""
import json, time, urllib.request, subprocess, os, sys, re

os.environ['no_proxy'] = '127.0.0.1,localhost'

SERVER = '/home/finestcrtn/.local/share/kotoba-llama/llama.cpp/build/bin/llama-server'
MODEL_DIR = '/home/finestcrtn/.local/share/kotoba-models'
RESULTS_DIR = '/tmp/benchmark_results'
PORT = 8099
REFS_DIR = os.path.expanduser('~/.local/share/com.kotoba.kotoba/references')

os.makedirs(RESULTS_DIR, exist_ok=True)

# Model registry: name -> (hf_repo, filename, size_mb)
MODELS = {
    'qwen3.5-0.8b': (
        'bartowski/Qwen_Qwen3.5-0.8B-GGUF',
        'Qwen_Qwen3.5-0.8B-Q4_K_M.gguf',
        580
    ),
    'lfm2.5-1.2b': (
        'LiquidAI/LFM2.5-1.2B-Instruct-GGUF',
        'LFM2.5-1.2B-Instruct-Q4_K_M.gguf',
        731
    ),
    'lfm2.5-1.2b-qad': (
        'LiquidAI/LFM2.5-1.2B-Instruct-GGUF',
        'LFM2.5-1.2B-Instruct-QAD-Q4_0.gguf',
        696
    ),
    'minicpm5-1b': (
        'openbmb/MiniCPM5-1B-GGUF',
        'MiniCPM5-1B-Q4_K_M.gguf',
        688
    ),
    'bonsai-8b': (
        'prism-ml/Bonsai-8B-gguf',
        'Bonsai-8B-Q1_0.gguf',
        1160
    ),
    'gemma4-e2b': (None, 'google_gemma-4-E2B-it-Q4_K_M.gguf', 3300),  # already on disk
}

def download_model(name):
    """Download GGUF from HuggingFace if not already present."""
    repo, filename, _ = MODELS[name]
    if repo is None:
        # Already on disk
        path = os.path.join(MODEL_DIR, filename)
        if os.path.exists(path):
            return path
        print(f"ERROR: {filename} not found at {path}")
        return None

    path = os.path.join(MODEL_DIR, filename)
    if os.path.exists(path) and os.path.getsize(path) > 100_000_000:
        print(f"  Already downloaded: {filename} ({os.path.getsize(path) / 1e6:.0f} MB)")
        return path

    url = f"https://huggingface.co/{repo}/resolve/main/{filename}"
    print(f"  Downloading {filename} from {repo}...")
    print(f"  URL: {url}")

    try:
        tmp_path = path + '.tmp'
        req = urllib.request.Request(url)
        with urllib.request.urlopen(req, timeout=600) as resp:
            total = int(resp.headers.get('Content-Length', 0))
            downloaded = 0
            start = time.time()
            with open(tmp_path, 'wb') as f:
                while True:
                    chunk = resp.read(8192)
                    if not chunk:
                        break
                    f.write(chunk)
                    downloaded += len(chunk)
                    if total > 0:
                        pct = downloaded / total * 100
                        elapsed = time.time() - start
                        speed = downloaded / elapsed / 1e6 if elapsed > 0 else 0
                        print(f"\r  {pct:.0f}% ({downloaded/1e6:.0f}/{total/1e6:.0f} MB) {speed:.1f} MB/s", end='', flush=True)
        print()
        os.rename(tmp_path, path)
        print(f"  Downloaded: {filename} ({os.path.getsize(path) / 1e6:.0f} MB)")
        return path
    except Exception as e:
        print(f"  ERROR downloading: {e}")
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        return None

def start_server(model_path):
    """Start llama-server with the model."""
    subprocess.run(['pkill', '-f', f'llama-server.*{PORT}'], capture_output=True)
    time.sleep(2)

    args = [
        SERVER, '-m', model_path,
        '-ngl', '99', '--jinja', '--reasoning', 'off',
        '--alias', 'local', '--host', '127.0.0.1', '--port', str(PORT),
        '--flash-attn', 'on', '-ctk', 'q8_0', '-ctv', 'q8_0',
        '-c', '4096', '-t', '10', '-b', '512'
    ]

    log_path = f'/tmp/llama_bench_{os.path.basename(model_path)}.log'
    proc = subprocess.Popen(args, stdout=open(log_path, 'w'), stderr=subprocess.STDOUT)

    for i in range(60):
        try:
            resp = urllib.request.urlopen(f'http://127.0.0.1:{PORT}/health', timeout=2)
            if b'ok' in resp.read():
                print(f"  Server ready in {i+1}s")
                return proc
        except:
            pass
        time.sleep(1)

    print("  ERROR: Server failed to start")
    proc.kill()
    return None

def call_llm(system_prompt, user_msg, max_tokens=256):
    """Call the LLM and return (reply, parsed_json, time_ms, prompt_tokens, completion_tokens)."""
    body = json.dumps({
        'model': 'local',
        'messages': [
            {'role': 'system', 'content': system_prompt},
            {'role': 'user', 'content': user_msg}
        ],
        'stream': False,
        'max_tokens': 256,
        'temperature': 0.4,
        'top_p': 0.9,
        'top_k': 40,
        'min_p': 0.05,
        'repeat_penalty': 1.1,
    })
    req = urllib.request.Request(
        f'http://127.0.0.1:{PORT}/v1/chat/completions',
        data=body.encode(),
        headers={'Content-Type': 'application/json'}
    )
    start = time.time()
    data = json.loads(urllib.request.urlopen(req, timeout=120).read())
    elapsed = (time.time() - start) * 1000
    reply = data['choices'][0]['message']['content']
    u = data.get('usage', {})
    prompt_tokens = u.get('prompt_tokens', 0)
    completion_tokens = u.get('completion_tokens', 0)

    # Parse JSON from reply
    parsed = None
    try:
        si = reply.index('{')
        ei = reply.rindex('}') + 1
        parsed = json.loads(reply[si:ei])
    except:
        pass

    return reply, parsed, elapsed, prompt_tokens, completion_tokens

def count_japanese(text):
    return sum(1 for c in text if '\u3040' <= c <= '\u9fff' or '\uf900' <= c <= '\ufaff')

def count_english(text):
    return sum(1 for c in text if 'a' <= c.lower() <= 'z')

def evaluate_quality(parsed, user_msg, mode_name):
    """Evaluate the quality of a parsed JSON response. Returns (score, issues)."""
    issues = []
    score = 10

    if parsed is None:
        return 0, ['FAIL: Not valid JSON']

    # Check reply field
    reply = parsed.get('reply', '')
    if not reply:
        issues.append('FAIL: No reply field')
        score -= 5

    # Check suggested_replies
    sr = parsed.get('suggested_replies', [])
    if not sr:
        issues.append('WARN: No suggested_replies')
        score -= 1

    # Check proposed_scene for roleplay
    if mode_name == 'roleplay' and 'begin' in user_msg.lower():
        if not parsed.get('proposed_scene'):
            issues.append('WARN: No proposed_scene for roleplay entry')
            score -= 2

    # Check language mixing
    if reply:
        jp = count_japanese(reply)
        en = count_english(reply)
        total = jp + en
        if total > 0:
            jp_pct = jp / total * 100
            if mode_name == 'free' and 'how do i say' in user_msg.lower():
                if jp_pct > 60:
                    issues.append(f'WARN: Too much Japanese ({jp_pct:.0f}%) for question-answer')
                    score -= 1
            if mode_name == 'learn':
                if jp_pct > 50:
                    issues.append(f'WARN: Too much Japanese ({jp_pct:.0f}%) for explanation')
                    score -= 1

    # Check for narrator voice
    if reply and ('Scene:' in reply or 'cozy' in reply.lower() or 'rainy day' in reply.lower()):
        issues.append('FAIL: Narrator voice detected')
        score -= 3

    # Check for translations in reply
    if reply and ('means' in reply.lower() or 'translates to' in reply.lower()):
        issues.append('FAIL: Translation in reply')
        score -= 2

    return max(score, 0), issues

def build_prompt(mode_name):
    """Build the full system prompt for a given mode."""
    with open(f'{REFS_DIR}/master.md') as f:
        master = f.read()
    with open(f'{REFS_DIR}/modes/{mode_name}.md') as f:
        mode = f.read()

    cefr = 'CEFR 1: maximum 10 words per sentence. Simple present/past only. Basic polite forms. No idioms/slang. LANGUAGE MIX: 75% native / 25% target. Target for simple sentences and examples. Native for instructions, explanations, feedback. ROLEPLAY: speak AS the character. One short Japanese line, then brief English prompt. No scene descriptions. No translations. suggested_replies: 2-4 words, in NATIVE (translated).'
    ui = '# User profile\n\n- Level: 1\n- Politeness: formal\n- Target language: Japanese\n- Native language: English\n\n## Learning history (auto)'
    refs = '<available-references>\n- level_0_curriculum (curriculum/l0.md)\n- level_1_curriculum (curriculum/l1.md)\n- cafe_barista (roleplays/cafe_barista.md): A café roleplay scenario\n</available-references>'
    env_b = '<env>\nToday: 2026-09-21\nModel: local</env>'
    fr = 'FINAL OUTPUT: Exactly one JSON object. Start with {. End with }.\nKeys: reply (string), has_correction (bool), user_mistake (string|null), better_phrase (string|null), explanation (string|null), suggested_replies (string[]), progress_topic (string|null), end_of_scene (bool), turn_type (string|null), mode (string|null), proposed_scene (string|null).\nNo Markdown. No text outside JSON. Never skip any key.'

    return f'{master}\n\n<mode:{mode_name}>\n{mode}\n</mode:{mode_name}>\n\n{env_b}\n\n<user-info>\n{ui}\n</user-info>\n\n<cefr>\n{cefr}\n</cefr>\n\n{refs}\n\n{fr}'

# Test scenarios
SCENARIOS = [
    ('free', 'konnichiwa, genki desu ka?', 'Greeting in target'),
    ('free', 'how do I say nice to meet you?', 'Question in native'),
    ('free', '今日は天気がいいね', 'Chat in target'),
    ('roleplay', 'ロールプレイを始めよう', 'Roleplay entry'),
    ('roleplay', 'いいよ！', 'Approve proposal'),
    ('learn', 'て形を教えて', 'Learn grammar'),
    ('learn', 'what does すみません mean?', 'Learn meaning'),
]

def test_model(name):
    """Download and test a single model."""
    print(f"\n{'='*70}")
    print(f"TESTING: {name}")
    print(f"{'='*70}")

    # Download
    model_path = download_model(name)
    if not model_path:
        print(f"SKIP: {name} — download failed")
        return None

    # Start server
    print(f"  Starting server...")
    proc = start_server(model_path)
    if not proc:
        print(f"SKIP: {name} — server failed to start")
        return None

    # Build prompts
    prompts = {}
    for mode_name in ['free', 'roleplay', 'learn']:
        prompts[mode_name] = build_prompt(mode_name)

    # Run scenarios
    results = []
    for mode_name, user_msg, description in SCENARIOS:
        print(f"\n  --- {mode_name.upper()}: {description} ---")
        try:
            reply, parsed, elapsed, prompt_toks, compl_toks = call_llm(
                prompts[mode_name], user_msg
            )
            score, issues = evaluate_quality(parsed, user_msg, mode_name)

            print(f"  Time: {elapsed:.0f}ms | Tokens: {prompt_toks} prompt, {compl_toks} completion")
            if parsed:
                print(f"  reply: {parsed.get('reply', 'MISSING')[:100]}")
                if parsed.get('proposed_scene'):
                    print(f"  proposed_scene: {parsed['proposed_scene'][:60]}")
            else:
                print(f"  RAW: {reply[:150]}")

            if issues:
                for issue in issues:
                    print(f"  ⚠ {issue}")
            else:
                print(f"  ✓ Score: {score}/10")

            results.append({
                'mode': mode_name,
                'user_msg': user_msg,
                'description': description,
                'time_ms': elapsed,
                'prompt_tokens': prompt_toks,
                'completion_tokens': compl_toks,
                'json_valid': parsed is not None,
                'reply': parsed.get('reply', '') if parsed else reply[:200],
                'proposed_scene': parsed.get('proposed_scene') if parsed else None,
                'score': score,
                'issues': issues,
            })
        except Exception as e:
            print(f"  ERROR: {e}")
            results.append({
                'mode': mode_name,
                'user_msg': user_msg,
                'description': description,
                'time_ms': 0,
                'error': str(e),
                'score': 0,
                'issues': [f'ERROR: {e}'],
            })

    # Stop server
    proc.terminate()
    proc.wait()
    time.sleep(2)

    # Calculate summary
    avg_time = sum(r['time_ms'] for r in results if r['time_ms'] > 0) / max(1, sum(1 for r in results if r['time_ms'] > 0))
    avg_score = sum(r['score'] for r in results) / len(results) if results else 0
    json_valid = sum(1 for r in results if r.get('json_valid'))

    summary = {
        'model': name,
        'gguf_file': MODELS[name][1],
        'gguf_size_mb': MODELS[name][2],
        'avg_time_ms': avg_time,
        'avg_score': avg_score,
        'json_valid_count': json_valid,
        'total_scenarios': len(results),
        'results': results,
    }

    # Save results
    result_path = os.path.join(RESULTS_DIR, f'{name}.json')
    with open(result_path, 'w') as f:
        json.dump(summary, f, indent=2, ensure_ascii=False)

    # Print summary
    print(f"\n{'='*70}")
    print(f"SUMMARY: {name}")
    print(f"{'='*70}")
    print(f"  Avg time: {avg_time:.0f}ms")
    print(f"  Avg score: {avg_score:.1f}/10")
    print(f"  JSON valid: {json_valid}/{len(results)}")
    print(f"  Results saved to: {result_path}")

    return summary

def main():
    # Get model name from args or find first untested
    if len(sys.argv) > 1:
        target = sys.argv[1]
    else:
        # Find first untested model
        for name in MODELS:
            result_path = os.path.join(RESULTS_DIR, f'{name}.json')
            if not os.path.exists(result_path):
                target = name
                break
        else:
            print("All models tested. Use 'python3 tool/model_benchmark.py <model>' to retest.")
            return

    if target not in MODELS:
        print(f"Unknown model: {target}")
        print(f"Available: {', '.join(MODELS.keys())}")
        return

    result = test_model(target)
    if result:
        print(f"\nDone. Run 'python3 tool/model_benchmark.py' to test next model.")
        print(f"Or 'python3 tool/model_benchmark.py <model>' to retest a specific model.")

if __name__ == '__main__':
    main()
