// The automatic layout (M14 step 13, D10): a flowsheet with no [diagram]
// laid out in layers left to right by elkjs's layered algorithm (Sugiyama's
// method: cycles broken depth first, layers, crossings minimised, Brandes
// and Köpf's placement), each symbol's ports fixed where the symbol has
// them, feeds in the first layer and products in the last, the model's
// order kept where it can be. Its places are rounded to cells; its lines are
// not used: the router draws every stream (route.ts). The same flowsheet
// gives the same places every time (elkjs is deterministic for one input
// and one seed).

import type { ELK, ElkExtendedEdge, ElkNode } from 'elkjs/lib/elk-api';
import { boundsOf, type Drawing, type Places } from './diagram';
import { cell } from './symbols';

/** Gaps in cells: between layers, and between blocks in a layer. */
export const spacing = { layers: 10, blocks: 6, margin: 2 };

/**
 * The elkjs graph for a drawing: every block with its ports fixed, every
 * wire from port to port. A port's side is elkjs's from its place on its
 * block (FIXED_POS): set too, it moved no block of the 24 flowsheets.
 */
export function graphOf(dr: Drawing): ElkNode {
  const px = (n: number) => n * cell;
  const children: ElkNode[] = dr.nodes.map((n) => ({
    id: n.id,
    width: px(n.d.w),
    height: px(n.d.h),
    layoutOptions: {
      'org.eclipse.elk.portConstraints': 'FIXED_POS',
      ...(n.kind === 'feed' ? { 'org.eclipse.elk.layered.layering.layerConstraint': 'FIRST' } : {}),
      ...(n.kind === 'product' ? { 'org.eclipse.elk.layered.layering.layerConstraint': 'LAST' } : {}),
    },
    ports: n.d.ports.map((p) => ({
      id: `${n.id}#${p.name}`,
      x: px(p.x),
      y: px(p.y),
      width: 0,
      height: 0,
    })),
  }));
  const edges: ElkExtendedEdge[] = dr.wires.map((w, i) => ({
    id: `e${i}`,
    sources: [`${w.from.node}#${w.from.port}`],
    targets: [`${w.to.node}#${w.to.port}`],
  }));
  return {
    id: 'root',
    // The algorithm, direction, routing, placement, cycle breaking, components
    // and seed are elkjs 0.12.2's own defaults, set so that a later elkjs
    // can't change them unseen (drawings.txt holds what they give).
    layoutOptions: {
      'org.eclipse.elk.algorithm': 'layered',
      'org.eclipse.elk.direction': 'RIGHT',
      'org.eclipse.elk.edgeRouting': 'ORTHOGONAL',
      'org.eclipse.elk.layered.spacing.nodeNodeBetweenLayers': String(px(spacing.layers)),
      'org.eclipse.elk.spacing.nodeNode': String(px(spacing.blocks)),
      'org.eclipse.elk.layered.spacing.edgeNodeBetweenLayers': String(px(3)),
      'org.eclipse.elk.spacing.edgeEdge': String(px(1)),
      'org.eclipse.elk.spacing.edgeNode': String(px(3)),
      'org.eclipse.elk.layered.nodePlacement.strategy': 'BRANDES_KOEPF',
      // Greedy cycle-breaking: over the 24 testdata flowsheets, routed, 13
      // crossings and 93 bends against depth-first's 21 and 95 (network
      // simplex placement 11 and 107, linear segments 9 and 165; step 13).
      'org.eclipse.elk.layered.cycleBreaking.strategy': 'GREEDY',
      'org.eclipse.elk.layered.considerModelOrder.strategy': 'NODES_AND_EDGES',
      'org.eclipse.elk.separateConnectedComponents': 'true',
      'org.eclipse.elk.randomSeed': '1',
      'org.eclipse.elk.padding': `[top=${px(spacing.margin)},left=${px(spacing.margin)},bottom=0,right=0]`,
    },
    children,
    edges,
  };
}

let elk: Promise<ELK> | null = null;

/** elkjs, loaded once when a layout is first wanted: it's large, and most files have their own. */
function elkOf(): Promise<ELK> {
  elk ??= import('elkjs/lib/elk.bundled.js').then((m) => new m.default());
  return elk;
}

/**
 * elkjs loaded, compiled and run once, at a time no one waits on, on a
 * flowsheet's shape: blocks with their ports fixed, a split and a recycle,
 * so its cycle breaking, crossing minimisation, placement and routing have
 * all run. A flowsheet's first layout waited 340 to 470 ms for it, and 131
 * ms after a warm-up of two blocks and a line (step 17).
 */
export async function warmLayout(): Promise<void> {
  const block = (id: string): ElkNode => ({
    id,
    width: cell * 4,
    height: cell * 4,
    layoutOptions: { 'org.eclipse.elk.portConstraints': 'FIXED_POS' },
    ports: [
      { id: `${id}#in`, x: 0, y: cell * 2, width: 0, height: 0 },
      { id: `${id}#out`, x: cell * 4, y: cell, width: 0, height: 0 },
      { id: `${id}#out2`, x: cell * 4, y: cell * 3, width: 0, height: 0 },
    ],
  });
  const line = (id: string, from: string, to: string): ElkExtendedEdge => ({
    id,
    sources: [`${from}#out`],
    targets: [`${to}#in`],
  });
  await (
    await elkOf()
  ).layout({
    ...graphOf({ nodes: [], wires: [] }),
    children: ['a', 'b', 'c', 'd', 'e', 'f'].map(block),
    edges: [
      line('1', 'a', 'b'),
      line('2', 'b', 'c'),
      line('3', 'c', 'd'),
      { id: '4', sources: ['c#out2'], targets: ['e#in'] },
      line('5', 'e', 'b'),
      line('6', 'd', 'f'),
    ],
  });
}

/** Every block's place by the layered layout, in cells. */
export async function autoLayout(dr: Drawing): Promise<Places> {
  if (!dr.nodes.length) return new Map();
  const out = await (await elkOf()).layout(graphOf(dr));
  return new Map(
    (out.children ?? []).map((c) => [c.id, { x: Math.round((c.x ?? 0) / cell), y: Math.round((c.y ?? 0) / cell) }]),
  );
}

/**
 * The places for the blocks the file doesn't place, where it places some:
 * the automatic layout of the whole, the unplaced blocks' part of it set
 * below what the file places, so nothing lands on a placed block.
 */
export function fillPlaces(dr: Drawing, placed: ReadonlySet<string>, auto: Places): Places {
  if (!placed.size) return auto;
  const fixed = dr.nodes.filter((n) => placed.has(n.id));
  // A block the layout hasn't placed (a layout older than the file) starts at its origin.
  const loose = dr.nodes
    .filter((n) => !placed.has(n.id))
    .map((n) => ({ id: n.id, at: auto.get(n.id) ?? { x: 0, y: 0 } }));
  const below = boundsOf({ nodes: fixed, wires: [] }, []);
  const x0 = Math.min(...loose.map((n) => n.at.x));
  const y0 = Math.min(...loose.map((n) => n.at.y));
  return new Map(
    loose.map((n) => [n.id, { x: below.x + n.at.x - x0, y: below.y + below.h + spacing.layers + n.at.y - y0 }]),
  );
}
