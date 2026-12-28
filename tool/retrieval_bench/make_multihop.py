# make_multihop.py MUSIQUE.jsonl DIR [N]: multihop.json from a MuSiQue file that is already there (nothing is downloaded; see README.md
# for where it is from and its licence). Every paragraph of the chosen questions is a note; a question is answered only when the text of
# every step of it was given.
import json, os, random, re, sys

source, out = sys.argv[1], sys.argv[2]
most = int(sys.argv[3]) if len(sys.argv) > 3 else 200
os.makedirs(out, exist_ok=True)
norm = lambda t: re.sub(r'\s+', ' ', t).strip()
sentences = lambda t: [s for s in re.split(r'(?<=[.!?])\s+', norm(t)) if s]
starts = lambda t: [s[:40] for s in (sentences(t) if len(t) > 160 else [t]) if len(s) >= 15]

rows = [json.loads(l) for l in open(source, encoding='utf-8')]
rows = [r for r in rows if r.get('answerable', True)]
random.Random(7).shuffle(rows)
notes, ids, questions = [], {}, []
for row in rows[:most]:
    paragraphs = {p['idx']: p for p in row['paragraphs']}
    for p in paragraphs.values():
        key = (p['title'], norm(p['paragraph_text']))
        if key not in ids:
            ids[key] = f'm{len(notes)}'
            notes.append({'id': ids[key], 'title': p['title'], 'folder': None, 'kind': 'document', 'pages': [[key[1]]], 'starts': [starts(key[1])]})
    hops = []
    for step in row['question_decomposition']:
        p = paragraphs[step['paragraph_support_idx']]
        text = norm(p['paragraph_text'])
        answer = norm(str(step['answer'])).lower()
        said = [s for s in sentences(text) if answer in s.lower()]
        hops.append({'note': ids[(p['title'], text)], 'need': [(said or sentences(text))[0][:120]]})
    questions.append({'type': 'multi', 'id': len(questions), 'lang': 'en', 'q': row['question'], 'hops': hops})
json.dump({'notes': notes, 'questions': questions}, open(os.path.join(out, 'multihop.json'), 'w'), ensure_ascii=False)
print(len(notes), 'notes,', len(questions), 'questions')
