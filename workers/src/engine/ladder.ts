import { createHash } from 'node:crypto';
import type { RatedProblem, TagScore, WeaknessResult } from './weakness.js';

export type LadderCandidate = RatedProblem;

export interface ServedProblem {
  problemKey: string | null;
  canonicalKey: string | null;
  day: string;
}

export interface LadderSlot {
  slot: 1 | 2 | 3;
  problemKey: string | null;
  targetTag: string | null;
  tag2: string | null;
  ratingLo: number;
  ratingHi: number;
  justification: string;
  justificationSrc: 'template';
  status: 'pending' | 'unavailable';
}

export interface GenerateLadderInput {
  userId: string;
  localDate: string;
  rating: number;
  ratingOffset?: number;
  weakness: WeaknessResult;
  unexploredTags: string[];
  candidates: LadderCandidate[];
  solvedProblemKeys: string[];
  solvedCanonicalKeys: string[];
  recentlyServed: ServedProblem[];
}

interface RatingWindow {
  lo: number;
  hi: number;
}

interface TagPair {
  tag: string;
  tag2?: string;
  acRate?: number;
}

const COLD_START_ORDER = [
  'implementation',
  'math',
  'greedy',
  'brute force',
  'constructive algorithms',
  'sortings',
  'strings',
  'binary search',
  'dp',
  'graphs',
];

export function localDateInTimeZone(instant: number, timeZone: string): string {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(instant);
  const values = Object.fromEntries(parts.map(({ type, value }) => [type, value]));
  return `${values.year}-${values.month}-${values.day}`;
}

export function unexploredCatalogTags(
  candidates: RatedProblem[],
  tagScores: Pick<TagScore, 'tag' | 'status'>[],
): string[] {
  const scored = new Set(tagScores.filter(({ status }) => status === 'scored').map(({ tag }) => tag));
  return [...new Set(candidates.flatMap(({ tags }) =>
    tags.filter((tag) => !tag.startsWith('*') && !scored.has(tag)),
  ))].sort();
}

export function generateLadder(input: GenerateLadderInput): LadderSlot[] {
  const baseRating = Math.max(800, input.rating + (input.ratingOffset ?? 0));
  const random = seededRandom(`${input.userId}|${input.localDate}`);
  const solvedProblemKeys = new Set(input.solvedProblemKeys);
  const solvedCanonicalKeys = new Set(input.solvedCanonicalKeys);
  const recentCutoff = shiftDate(input.localDate, -13);
  const servedProblemKeys = new Set(
    input.recentlyServed
      .filter(({ day }) => day >= recentCutoff && day <= input.localDate)
      .map(({ problemKey }) => problemKey)
      .filter((key): key is string => key != null),
  );
  const servedCanonicalKeys = new Set(
    input.recentlyServed
      .filter(({ day }) => day >= recentCutoff && day <= input.localDate)
      .map(({ canonicalKey }) => canonicalKey)
      .filter((key): key is string => key != null),
  );
  const eligible = input.candidates.filter((candidate) =>
    candidate.rating != null &&
    candidate.contestId != null &&
    candidate.contestPhase === 'FINISHED' &&
    !candidate.isSpecial &&
    !candidate.tags.some((tag) => tag.toLowerCase() === '*special') &&
    !candidate.contestName?.toLowerCase().includes('april fools') &&
    !solvedProblemKeys.has(candidate.problemKey) &&
    !solvedCanonicalKeys.has(candidate.canonicalKey) &&
    !servedProblemKeys.has(candidate.problemKey) &&
    !servedCanonicalKeys.has(candidate.canonicalKey),
  );

  const slots: LadderSlot[] = [];
  const usedContests = new Set<number>();
  const rankedTags = input.weakness.tags
    .filter((tag) => tag.status === 'scored' && tag.weakness != null)
    .sort((a, b) =>
      b.weakness! - a.weakness! || b.attempts - a.attempts || a.tag.localeCompare(b.tag));
  const unexplored = [...new Set(input.unexploredTags)];
  const weakTopThree = rankedTags.slice(0, 3).map(({ tag, weakness }) => ({ tag, weakness: weakness! }));

  const warmupRanked = rankedTags.slice(1, 6);
  const warmupPrimary = [...warmupRanked].sort((a, b) =>
    b.friction14 - a.friction14 ||
    b.weakness! - a.weakness! ||
    a.tag.localeCompare(b.tag),
  )[0];
  const warmupOrder = warmupPrimary
    ? [warmupPrimary, ...warmupRanked.filter(({ tag }) => tag !== warmupPrimary.tag)]
    : [];
  const warmupBase = { lo: baseRating - 100, hi: baseRating };
  const warmupChoice = chooseByFallbacks(
    eligible,
    warmupOrder.map((tag) => ({ tag: tag.tag })),
    warmupBase,
    200,
    new Set(),
    true,
    random,
  );
  slots.push(
    makeSlot(
      1,
      warmupChoice,
      warmupBase,
      warmupPrimary?.tag ?? null,
      null,
      (chosenTag, candidate) =>
        `Warm-up on ${chosenTag} at ${candidate.rating}. Build momentum before the core problem.`,
      `Warm-up on ${warmupPrimary?.tag ?? 'a focus tag'} near ${baseRating}. Build momentum before the core problem.`,
    ),
  );
  if (warmupChoice) usedContests.add(warmupChoice.candidate.contestId!);

  const weakest = rankedTags[0];
  const coreBase = { lo: baseRating, hi: baseRating + 100 };
  const coreTags = weakest
    ? [weakest, ...rankedTags.slice(1)].map((tag) => ({ tag: tag.tag, acRate: tag.acRate ?? 0 }))
    : coldStartTags(unexplored);
  const warmupTag = warmupChoice?.pair.tag;
  const coreFallbackTags = coreTags.slice(1);
  const coreSelectionTags = [
    ...coreTags.slice(0, 1),
    ...coreFallbackTags.filter(({ tag }) => tag !== warmupTag),
    ...coreFallbackTags.filter(({ tag }) => tag === warmupTag),
  ];
  const coreChoice = chooseByFallbacks(
    eligible,
    coreSelectionTags,
    coreBase,
    200,
    usedContests,
    true,
    random,
  );
  const corePrimary = coreTags[0];
  slots.push(
    makeSlot(
      2,
      coreChoice,
      coreBase,
      corePrimary?.tag ?? null,
      null,
      (chosenTag) => {
        const score = coreTags.find(({ tag }) => tag === chosenTag);
        if (score?.acRate == null) {
          return `Core drill: ${chosenTag} is unexplored. Build your first baseline.`;
        }
        return `Core drill: ${chosenTag} is your weakest tag, ${Math.round(score.acRate * 100)}% AC in this band.`;
      },
      corePrimary
        ? `Core drill: ${corePrimary.tag} is unexplored. Build your first baseline.`
        : 'Core drill: no scored or unexplored tag is available today.',
    ),
  );
  if (coreChoice) usedContests.add(coreChoice.candidate.contestId!);

  const stretchBase = { lo: baseRating + 150, hi: baseRating + 250 };
  const stretchPairs = input.weakness.strongTags.flatMap((strongTag) =>
    weakTopThree
      .filter(({ tag }) => tag !== strongTag)
      .map(({ tag }) => ({ tag: strongTag, tag2: tag })),
  );
  const coldStretchPairs = rankedTags.length === 0
    ? unexplored.flatMap((tag, index) =>
      unexplored.slice(index + 1).map((tag2) => ({ tag, tag2 })),
    )
    : [];
  const stretchChoices = stretchPairs.length > 0 ? stretchPairs : coldStretchPairs;
  const stretchChoice = chooseByFallbacks(
    eligible,
    stretchChoices,
    stretchBase,
    500,
    usedContests,
    false,
    random,
  );
  const stretchPrimary = stretchChoices[0];
  slots.push(
    makeSlot(
      3,
      stretchChoice,
      stretchBase,
      stretchPrimary?.tag ?? null,
      stretchPrimary?.tag2 ?? null,
      (tag, candidate, tag2) =>
        stretchPairs.length > 0
          ? `Stretch: pairs your strong ${tag} with weak ${tag2} at ${candidate.rating}.`
          : `Stretch: explore ${tag} + ${tag2} at ${candidate.rating}.`,
      stretchPrimary
        ? `Stretch: explore ${stretchPrimary.tag} + ${stretchPrimary.tag2} near ${baseRating}.`
        : 'Stretch: no strong and weak tag pair is available today.',
    ),
  );

  return slots;
}

function chooseByFallbacks(
  candidates: LadderCandidate[],
  tagPairs: TagPair[],
  base: RatingWindow,
  minimumSolved: number,
  excludedContests: Set<number>,
  relaxTo50: boolean,
  random: () => number,
): { candidate: LadderCandidate; pair: TagPair; window: RatingWindow } | null {
  if (tagPairs.length === 0) return null;
  const expanded = { lo: Math.max(800, base.lo - 100), hi: base.hi };
  const primary = tagPairs[0]!;
  const primaryBase = pickCandidate(candidates, [primary], base, minimumSolved, excludedContests, random);
  if (primaryBase) return primaryBase;

  const primaryExpanded = pickCandidate(candidates, [primary], expanded, minimumSolved, excludedContests, random);
  if (primaryExpanded) return primaryExpanded;

  for (const pair of tagPairs.slice(1)) {
    const choice = pickCandidate(candidates, [pair], expanded, minimumSolved, excludedContests, random);
    if (choice) return choice;
  }

  if (relaxTo50 && minimumSolved > 50) {
    for (const pair of tagPairs) {
      const choice = pickCandidate(candidates, [pair], expanded, 50, excludedContests, random);
      if (choice) return choice;
    }
  }
  return null;
}

function pickCandidate(
  candidates: LadderCandidate[],
  pairs: TagPair[],
  window: RatingWindow,
  minimumSolved: number,
  excludedContests: Set<number>,
  random: () => number,
): { candidate: LadderCandidate; pair: TagPair; window: RatingWindow } | null {
  for (const pair of pairs) {
    const matching = candidates
      .filter((candidate) =>
        candidate.rating! >= window.lo &&
        candidate.rating! <= window.hi &&
        candidate.solvedCount >= minimumSolved &&
        !excludedContests.has(candidate.contestId!) &&
        candidate.tags.includes(pair.tag) &&
        (pair.tag2 == null || candidate.tags.includes(pair.tag2)),
      )
      .map((candidate) => ({
        candidate,
        score: Math.log10(candidate.solvedCount) +
          0.5 * Number(candidate.tags.includes(pair.tag)) +
          0.5 * Number(pair.tag2 != null && candidate.tags.includes(pair.tag2)),
      }))
      .sort((a, b) => b.score - a.score || a.candidate.problemKey.localeCompare(b.candidate.problemKey))
      .slice(0, 8);
    if (matching.length > 0) {
      return {
        candidate: matching[Math.floor(random() * matching.length)]!.candidate,
        pair,
        window,
      };
    }
  }
  return null;
}

function makeSlot(
  slot: LadderSlot['slot'],
  choice: ReturnType<typeof chooseByFallbacks>,
  base: RatingWindow,
  targetTag: string | null,
  tag2: string | null,
  justification: (tag: string, candidate: LadderCandidate, tag2: string | null) => string,
  unavailableText: string,
): LadderSlot {
  return {
    slot,
    problemKey: choice?.candidate.problemKey ?? null,
    targetTag: choice?.pair.tag ?? targetTag,
    tag2: choice?.pair.tag2 ?? tag2,
    ratingLo: choice?.window.lo ?? base.lo,
    ratingHi: choice?.window.hi ?? base.hi,
    justification: choice
      ? justification(choice.pair.tag, choice.candidate, choice.pair.tag2 ?? null)
      : unavailableText,
    justificationSrc: 'template',
    status: choice ? 'pending' : 'unavailable',
  };
}

function coldStartTags(unexplored: string[]): TagPair[] {
  const available = new Set(unexplored);
  return COLD_START_ORDER.filter((tag) => available.has(tag)).map((tag) => ({ tag }));
}

function shiftDate(date: string, days: number): string {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
}

function seededRandom(seed: string): () => number {
  const digest = createHash('sha256').update(seed).digest();
  let state = digest.readUInt32BE(0) || 0x6d2b79f5;
  return () => {
    state ^= state << 13;
    state ^= state >>> 17;
    state ^= state << 5;
    return (state >>> 0) / 0x1_0000_0000;
  };
}
