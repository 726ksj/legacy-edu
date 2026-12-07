// 단어장 엑셀 업로드의 헤더/행 검증. ExcelJS와 무관한 순수 함수로 두어
// 서버 액션(미리보기·등록)과 단위 테스트가 같은 규칙을 쓴다.

import { languageError } from "./textChecks";

export const EXAMPLE_MEANING_HEADER = "예시 문장 뜻";

// 한 번에 올릴 수 있는 단어 수.
export const MAX_VOCAB_ROWS = 2000;

export const REQUIRED_VOCAB_HEADERS = ["단어", "뜻", "예시 문장", EXAMPLE_MEANING_HEADER] as const;

// "예시 문장 뜻" 열도 아래 이름 중 어느 것으로 적어도 같은 열로 취급한다.
const EXAMPLE_MEANING_HEADER_ALIASES = ["예시 문장 뜻", "예시문장뜻", "예문 뜻", "예문뜻"];

// "예시 문장" 열은 아래 이름 중 어느 것으로 적어도 같은 열로 취급한다.
const EXAMPLE_HEADER_ALIASES = ["예시 문장", "예시문장", "예문"];

export interface VocabRowInput {
  row: number;
  word: string;
  meaning: string;
  example: string;
  exampleMeaning: string;
}

export interface VocabPreviewRow extends VocabRowInput {
  // 이 행의 오류 사유. 없으면 정상.
  error?: string;
}

export function normalizeHeader(header: string): string {
  const trimmed = header.trim();
  if (EXAMPLE_MEANING_HEADER_ALIASES.includes(trimmed)) return EXAMPLE_MEANING_HEADER;
  return EXAMPLE_HEADER_ALIASES.includes(trimmed) ? "예시 문장" : trimmed;
}

// 필수 열(단어, 뜻, 예시 문장, 예시 문장 뜻) 중 엑셀 첫 행에 없는 것의 이름.
export function findMissingHeaders(headers: string[]): string[] {
  const normalized = new Set(headers.map(normalizeHeader));
  return REQUIRED_VOCAB_HEADERS.filter((header) => !normalized.has(header));
}

// 행별 오류를 붙인다: 단어/뜻/예시 문장/예시 문장 뜻은 모두 필수이고, 예시 문장에는
// 단어가 들어 있어야 하며(아래 exampleHasWord), 같은 단어는 한 번만 쓸 수 있다(대소문자 무시).
export function annotateVocabRows(rows: VocabRowInput[]): VocabPreviewRow[] {
  const firstRowOfWord = new Map<string, number>();

  return rows.map((input) => {
    const word = input.word.trim();
    const meaning = input.meaning.trim();
    const example = input.example.trim();
    const exampleMeaning = input.exampleMeaning.trim();
    const row: VocabPreviewRow = {
      row: input.row,
      word,
      meaning,
      example,
      exampleMeaning,
    };

    const missing = [
      !word && "단어",
      !meaning && "뜻",
      !example && "예시 문장",
      !exampleMeaning && EXAMPLE_MEANING_HEADER,
    ].filter(Boolean);
    if (missing.length > 0) {
      row.error = `${missing.join(", ")}이(가) 비어 있습니다.`;
      return row;
    }

    const language = languageError(
      [
        ["단어", word],
        ["예시 문장", example],
      ],
      [
        ["뜻", meaning],
        [EXAMPLE_MEANING_HEADER, exampleMeaning],
      ],
    );
    if (language) {
      row.error = language;
      return row;
    }
    // 짝이 맞는 [ ]를 지운 뒤에도 대괄호가 남으면 짝이 맞지 않는 것이다.
    if (/[[\]]/.test(stripExampleMarks(example))) {
      row.error = "예시 문장의 [대괄호] 짝이 맞지 않습니다.";
      return row;
    }
    if (!exampleHasWord(word, example)) {
      row.error =
        "예시 문장에 단어가 없습니다. 형태가 바뀐 표현이면 예시 문장에서 [대괄호]로 감싸주세요.";
      return row;
    }

    const key = word.toLowerCase();
    const first = firstRowOfWord.get(key);
    if (first !== undefined) {
      row.error = `${first}행과 같은 단어입니다.`;
    } else {
      firstRowOfWord.set(key, input.row);
    }
    return row;
  });
}

// ---------------------------------------------------------------------------
// 예시 문장에 단어가 들어 있는지 확인한다.
//
// 학생은 예시 문장으로 단어의 쓰임을 익히므로, 단어가 빠진 예시 문장은 오류로 본다.
// 단어는 문장 안에서 모양이 바뀌기 쉬워(study → studied, run → ran) 아래를 모두 인정한다.
//  - 규칙 변화: -s/-es/-ies, -ed/-d/-ied, -ing, -er/-est, -ly, 끝 자음 겹침, -ves 등
//  - 자주 쓰는 불규칙 동사(be, go → went 등)
//  - 숙어의 자리 표시어(one's, oneself, sb, sth, someone, ~ 등)는 건너뛴다
// 그래도 인정되지 않는 형태라면 예시 문장에서 그 표현을 [대괄호]로 감싸면 통과한다.
// 대괄호는 저장할 때 지운다(stripExampleMarks).

const PLACEHOLDERS = new Set([
  "be",
  "one",
  "one's",
  "ones",
  "oneself",
  "someone",
  "someone's",
  "somebody",
  "something",
  "sb",
  "sb's",
  "sth",
  // "A as well as B"처럼 자리를 나타내는 글자
  "a",
  "b",
  "an",
  "the",
  "~",
  "~ing",
  "doing",
  "to-v",
  "v",
]);

// 원형 → 불규칙 변화형.
const IRREGULAR: Record<string, string[]> = {
  be: ["am", "is", "are", "was", "were", "been", "being"],
  have: ["has", "had", "having"],
  do: ["does", "did", "done", "doing"],
  go: ["goes", "went", "gone"],
  arise: ["arose", "arisen"],
  bear: ["bore", "born", "borne"],
  beat: ["beaten"],
  become: ["became"],
  begin: ["began", "begun"],
  bend: ["bent"],
  bind: ["bound"],
  bite: ["bit", "bitten"],
  blow: ["blew", "blown"],
  break: ["broke", "broken"],
  bring: ["brought"],
  build: ["built"],
  burn: ["burnt"],
  buy: ["bought"],
  catch: ["caught"],
  choose: ["chose", "chosen"],
  come: ["came"],
  creep: ["crept"],
  deal: ["dealt"],
  dig: ["dug"],
  draw: ["drew", "drawn"],
  dream: ["dreamt"],
  drink: ["drank", "drunk"],
  drive: ["drove", "driven"],
  eat: ["ate", "eaten"],
  fall: ["fell", "fallen"],
  feed: ["fed"],
  feel: ["felt"],
  fight: ["fought"],
  find: ["found"],
  flee: ["fled"],
  fly: ["flew", "flown", "flies"],
  forbid: ["forbade", "forbidden"],
  forget: ["forgot", "forgotten"],
  forgive: ["forgave", "forgiven"],
  freeze: ["froze", "frozen"],
  get: ["got", "gotten"],
  give: ["gave", "given"],
  grind: ["ground"],
  grow: ["grew", "grown"],
  hang: ["hung"],
  hear: ["heard"],
  hide: ["hid", "hidden"],
  hold: ["held"],
  keep: ["kept"],
  know: ["knew", "known"],
  lay: ["laid"],
  lead: ["led"],
  lean: ["leant"],
  leap: ["leapt"],
  leave: ["left"],
  lend: ["lent"],
  lie: ["lay", "lain", "lying"],
  light: ["lit"],
  lose: ["lost"],
  make: ["made"],
  mean: ["meant"],
  meet: ["met"],
  mislead: ["misled"],
  overcome: ["overcame"],
  pay: ["paid"],
  ride: ["rode", "ridden"],
  ring: ["rang", "rung"],
  rise: ["rose", "risen"],
  run: ["ran"],
  say: ["said"],
  see: ["saw", "seen"],
  seek: ["sought"],
  sell: ["sold"],
  send: ["sent"],
  shake: ["shook", "shaken"],
  shine: ["shone"],
  shoot: ["shot"],
  show: ["shown"],
  shrink: ["shrank", "shrunk"],
  sing: ["sang", "sung"],
  sink: ["sank", "sunk"],
  sit: ["sat"],
  sleep: ["slept"],
  slide: ["slid"],
  speak: ["spoke", "spoken"],
  spend: ["spent"],
  spin: ["spun"],
  spread: ["spread"],
  stand: ["stood"],
  steal: ["stole", "stolen"],
  stick: ["stuck"],
  sting: ["stung"],
  strike: ["struck", "stricken"],
  strive: ["strove", "striven"],
  swear: ["swore", "sworn"],
  sweep: ["swept"],
  swim: ["swam", "swum"],
  swing: ["swung"],
  take: ["took", "taken"],
  teach: ["taught"],
  tear: ["tore", "torn"],
  tell: ["told"],
  think: ["thought"],
  throw: ["threw", "thrown"],
  understand: ["understood"],
  undergo: ["underwent", "undergone"],
  undertake: ["undertook", "undertaken"],
  wake: ["woke", "woken"],
  wear: ["wore", "worn"],
  weep: ["wept"],
  win: ["won"],
  wind: ["wound"],
  withdraw: ["withdrew", "withdrawn"],
  write: ["wrote", "written"],
  // 형용사·명사 불규칙 변화
  good: ["better", "best"],
  well: ["better", "best"],
  bad: ["worse", "worst"],
  many: ["more", "most"],
  much: ["more", "most"],
  little: ["less", "least"],
  man: ["men"],
  woman: ["women"],
  child: ["children"],
  person: ["people"],
  foot: ["feet"],
  tooth: ["teeth"],
  mouse: ["mice"],
  goose: ["geese"],
  phenomenon: ["phenomena"],
  criterion: ["criteria"],
  crisis: ["crises"],
  analysis: ["analyses"],
  hypothesis: ["hypotheses"],
  thesis: ["theses"],
  basis: ["bases"],
  medium: ["media"],
  datum: ["data"],
  bacterium: ["bacteria"],
  stimulus: ["stimuli"],
  fungus: ["fungi"],
};

const VOWELS = new Set(["a", "e", "i", "o", "u"]);

// 한 단어의 규칙·불규칙 변화형.
function wordForms(base: string): Set<string> {
  const forms = new Set<string>([base, ...(IRREGULAR[base] ?? [])]);
  const add = (...items: string[]) => items.forEach((item) => forms.add(item));
  const last = base.at(-1) ?? "";
  const prev = base.at(-2) ?? "";
  const stem = base.slice(0, -1);

  add(base + "s", base + "es", base + "ed", base + "d", base + "ing", base + "er", base + "est");
  add(base + "ly", base + "ally");
  if (last === "e") {
    add(stem + "ing", stem + "ed", stem + "er", stem + "est", stem + "y");
    if (base.endsWith("ie")) add(base.slice(0, -2) + "ying");
  }
  if (last === "y" && !VOWELS.has(prev)) {
    add(stem + "ies", stem + "ied", stem + "ier", stem + "iest", stem + "ily", stem + "iness");
  }
  // 단모음 + 단자음으로 끝나면 자음을 겹친다(stop → stopped, big → bigger).
  const beforePrev = base.at(-3) ?? "";
  if (
    base.length >= 3 &&
    !VOWELS.has(last) &&
    !"wxy".includes(last) &&
    VOWELS.has(prev) &&
    !VOWELS.has(beforePrev)
  ) {
    add(base + last + "ed", base + last + "ing", base + last + "er", base + last + "est");
  }
  if (last === "f") add(stem + "ves");
  if (base.endsWith("fe")) add(base.slice(0, -2) + "ves");
  if (base.endsWith("le")) add(stem.slice(0, -1) + "ly");
  return forms;
}

// 예시 문장의 낱말(소문자). 소유격 's는 떼어 낸 형태도 함께 넣는다.
function exampleTokens(example: string): string[] {
  const tokens = example.toLowerCase().match(/[a-z]+(?:'[a-z]+)?/g) ?? [];
  return tokens.flatMap((token) => (token.endsWith("'s") ? [token, token.slice(0, -2)] : [token]));
}

// 단어(숙어 포함)에서 예시 문장에 꼭 있어야 하는 낱말 묶음. 괄호 안(선택 표현)과 자리 표시어는
// 뺀다. "his/her"처럼 /로 나눈 낱말은 그중 하나만 있으면 되는 한 묶음이다.
function requiredGroups(word: string): string[][] {
  const clean = (token: string) => token.replace(/[^a-z'~]/g, "");
  const keep = (token: string) => token !== "" && !PLACEHOLDERS.has(token) && /[a-z]/.test(token);
  return word
    .toLowerCase()
    .replace(/\([^)]*\)/g, " ")
    .split(/\s+/)
    .flatMap((chunk) => {
      const options = chunk.split("/").map(clean);
      if (options.length > 1) {
        // 자리 표시어가 하나라도 끼어 있으면(one's/his) 아무거나 와도 되는 자리다.
        return options.some((option) => option !== "" && !keep(option))
          ? []
          : [options.filter(keep)];
      }
      // well-known처럼 하이픈으로 이은 낱말은 조각마다 확인한다.
      return chunk.split("-").map(clean).filter(keep).map((token) => [token]);
    })
    .filter((group) => group.length > 0);
}

export function exampleHasWord(word: string, example: string): boolean {
  // 선생님이 [대괄호]로 직접 표시했으면 그 표시를 믿는다.
  if (/\[[^\]]+\]/.test(example)) return true;
  const groups = requiredGroups(word);
  if (groups.length === 0) return true;
  const tokens = exampleTokens(example);
  const appears = (base: string) => {
    const forms = wordForms(base);
    // 다섯 글자 이상이면 같은 어간으로 시작하는 낱말도 인정한다(develop → development).
    const prefix = base.length >= 5 ? base.replace(/[ey]$/, "") : null;
    return tokens.some((token) => forms.has(token) || (prefix !== null && token.startsWith(prefix)));
  };
  return groups.every((group) => group.some(appears));
}

// 저장할 때 예시 문장에서 [대괄호] 표시를 지운다.
export const stripExampleMarks = (example: string): string =>
  example.replace(/\[([^\]]*)\]/g, "$1");

export function countVocabErrors(rows: VocabPreviewRow[]): number {
  return rows.filter((row) => row.error).length;
}
