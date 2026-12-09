// v53: branch_summary (maalik ka dashboard) + stock_transfers — LIVE rules (firebase/firestore.rules).
// Firestore emulator only. Chalayen: npm test (firebase/rules-tests).
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { collection, doc, getDoc, getDocs, query, setDoc, updateDoc, deleteDoc, where } from 'firebase/firestore';

const rules = readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8');

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-ah-branches',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });
});
after(async () => { await env.cleanup(); });
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'branch_members/uid-b1'), { branchId: 'b1' });
    await setDoc(doc(db, 'branch_members/uid-b2'), { branchId: 'b2' });
    await setDoc(doc(db, 'branch_members/uid-b3'), { branchId: 'b3' });
    await setDoc(doc(db, 'branch_members/uid-owner'), { branchId: 'b1', owner: true });
    await setDoc(doc(db, 'branch_members/uid-fake'), { branchId: 'b2', owner: 'true' });
    await setDoc(doc(db, 'branch_summary/b1'), { branchId: 'b1', at: 1 });
    await setDoc(doc(db, 'inst_plans/p2'), { branchId: 'b2', planNo: 'Q-B20001', status: 'active' });
    await setDoc(doc(db, 'customers/c2'), { branchId: 'b2', name: 'Doosri branch ka customer' });
    await setDoc(doc(db, 'branch_summary/b2'), { branchId: 'b2', at: 1 });
    await setDoc(doc(db, 'stock_transfers/t1'), {
      id: 't1', fromBranch: 'b1', toBranch: 'b2', status: 'sent', items: [{ model: 'A15' }], sentAt: 1,
    });
  });
});

const as = (uid) => env.authenticatedContext(uid).firestore();
const anon = () => env.unauthenticatedContext().firestore();
const transfer = (from, to, extra = {}) => ({ id: 'tx', fromBranch: from, toBranch: to, status: 'sent', items: [{ model: 'X' }], ...extra });

test('branch_summary: apni likh / parh sake, doosri nahi', async () => {
  const b1 = as('uid-b1');
  await assertSucceeds(setDoc(doc(b1, 'branch_summary/b1'), { branchId: 'b1', at: 2, receivable: 5000 }));
  await assertSucceeds(getDoc(doc(b1, 'branch_summary/b1')));
  await assertFails(getDoc(doc(b1, 'branch_summary/b2')));
  await assertFails(setDoc(doc(b1, 'branch_summary/b2'), { branchId: 'b2', at: 2 }));
  await assertFails(setDoc(doc(b1, 'branch_summary/b1'), { branchId: 'b2', at: 2 }));
  await assertFails(getDocs(collection(b1, 'branch_summary')));
  await assertFails(getDoc(doc(anon(), 'branch_summary/b1')));
});

test('branch_summary: sirf owner == true (bool) sab parhe', async () => {
  await assertSucceeds(getDocs(collection(as('uid-owner'), 'branch_summary')));
  await assertSucceeds(getDoc(doc(as('uid-owner'), 'branch_summary/b2')));
  await assertFails(getDocs(collection(as('uid-fake'), 'branch_summary')));
  // owner bhi doosri branch ka khulasa likh nahi sakta, na asal data parh sakta
  await assertFails(setDoc(doc(as('uid-owner'), 'branch_summary/b2'), { branchId: 'b2', at: 9 }));
});

test('stock_transfers: sirf apni branch se bhejna, sahi shakal', async () => {
  const b1 = as('uid-b1');
  await assertSucceeds(setDoc(doc(b1, 'stock_transfers/n1'), transfer('b1', 'b2')));
  await assertFails(setDoc(doc(b1, 'stock_transfers/n2'), transfer('b2', 'b3')));
  await assertFails(setDoc(doc(b1, 'stock_transfers/n3'), transfer('b1', 'b1')));
  await assertFails(setDoc(doc(b1, 'stock_transfers/n4'), transfer('b1', 'b2', { status: 'received' })));
  await assertFails(setDoc(doc(b1, 'stock_transfers/n5'), transfer('b1', 'b2', { items: [] })));
  await assertFails(setDoc(doc(as('unprovisioned'), 'stock_transfers/n6'), transfer('b1', 'b2')));
});

test('stock_transfers: bhejne / lene wali parh sake (query bhi), teesri nahi', async () => {
  await assertSucceeds(getDoc(doc(as('uid-b1'), 'stock_transfers/t1')));
  await assertSucceeds(getDoc(doc(as('uid-b2'), 'stock_transfers/t1')));
  await assertFails(getDoc(doc(as('uid-b3'), 'stock_transfers/t1')));
  await assertSucceeds(getDocs(query(collection(as('uid-b2'), 'stock_transfers'), where('toBranch', '==', 'b2'))));
  await assertSucceeds(getDocs(query(collection(as('uid-b1'), 'stock_transfers'), where('fromBranch', '==', 'b1'))));
  await assertFails(getDocs(query(collection(as('uid-b3'), 'stock_transfers'), where('toBranch', '==', 'b2'))));
});

test('stock_transfers: lene wali received, bhejne wali cancelled — sirf ek dafa, sirf status', async () => {
  await assertFails(updateDoc(doc(as('uid-b1'), 'stock_transfers/t1'), { status: 'received', doneAt: 2 }));
  await assertFails(updateDoc(doc(as('uid-b3'), 'stock_transfers/t1'), { status: 'received', doneAt: 2 }));
  await assertFails(updateDoc(doc(as('uid-b2'), 'stock_transfers/t1'), { status: 'received', items: [] }));
  await assertFails(updateDoc(doc(as('uid-b2'), 'stock_transfers/t1'), { status: 'cancelled', doneAt: 2 }));
  await assertSucceeds(updateDoc(doc(as('uid-b2'), 'stock_transfers/t1'), { status: 'received', doneAt: 2, doneBy: 'x', updatedAt: 2 }));
  // dobara nahi (pehle hi received)
  await assertFails(updateDoc(doc(as('uid-b1'), 'stock_transfers/t1'), { status: 'cancelled', doneAt: 3 }));
  await assertFails(deleteDoc(doc(as('uid-b1'), 'stock_transfers/t1')));
});

test('stock_transfers: bhejne wali (pending) cancel kar sake', async () => {
  await assertSucceeds(updateDoc(doc(as('uid-b1'), 'stock_transfers/t1'), { status: 'cancelled', doneAt: 2, updatedAt: 2 }));
  await assertFails(updateDoc(doc(as('uid-b2'), 'stock_transfers/t1'), { status: 'received', doneAt: 3 }));
});

test('owner: doosri branch ka record PARH sake (query bhi), likh / mita na sake', async () => {
  const o = as('uid-owner');
  await assertSucceeds(getDoc(doc(o, 'inst_plans/p2')));
  await assertSucceeds(getDocs(query(collection(o, 'customers'), where('branchId', '==', 'b2'))));
  await assertFails(updateDoc(doc(o, 'inst_plans/p2'), { status: 'completed' }));
  await assertFails(setDoc(doc(o, 'customers/new'), { branchId: 'b2', name: 'x' }));
  await assertFails(deleteDoc(doc(o, 'customers/c2')));
});

test('owner nahi: doosri branch ka record band (owner: "true" string bhi nahi chalta)', async () => {
  await assertFails(getDoc(doc(as('uid-b1'), 'inst_plans/p2')));
  await assertFails(getDocs(query(collection(as('uid-b1'), 'customers'), where('branchId', '==', 'b2'))));
  // uid-fake (owner: "true" string) b2 ka member hai — b1 ka record use nahi milta
  await assertFails(getDocs(query(collection(as('uid-fake'), 'customers'), where('branchId', '==', 'b1'))));
});

// ---- App ke andar naya phone jorna (join_requests + owner approval) ----
test('join_requests: naya phone sirf apni darkhwast likhe; doosre ki nahi', async () => {
  const n = as('uid-new');
  await assertSucceeds(setDoc(doc(n, 'join_requests/uid-new'), { branchId: 'b1', name: 'Ali phone', device: 'Android', at: 1 }));
  await assertSucceeds(getDoc(doc(n, 'join_requests/uid-new')));
  await assertFails(setDoc(doc(n, 'join_requests/uid-b2'), { branchId: 'b1', name: 'x', at: 1 }));
  await assertFails(setDoc(doc(n, 'join_requests/uid-new'), { branchId: 'b1', name: 'x', at: 1, owner: true }));
  await assertFails(setDoc(doc(anon(), 'join_requests/uid-new'), { branchId: 'b1', name: 'x', at: 1 }));
  // staff doosron ki darkhwasten nahi dekh sakta
  await assertFails(getDocs(collection(as('uid-b1'), 'join_requests')));
});

test('owner: darkhwast dekhe, manzoor kare (staff), owner na bana sake, apna na badle', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'join_requests/uid-new'), { branchId: 'b2', name: 'Ali', at: 1 });
  });
  const o = as('uid-owner');
  await assertSucceeds(getDocs(collection(o, 'join_requests')));
  await assertFails(setDoc(doc(o, 'branch_members/uid-new'), { branchId: 'b2', owner: true }));
  await assertFails(setDoc(doc(o, 'branch_members/uid-new'), { branchId: 'b2', role: 'boss' }));
  await assertFails(setDoc(doc(o, 'branch_members/uid-new'), { branchId: 'b2', approvedBy: 'someone-else' }));
  await assertFails(setDoc(doc(o, 'branch_members/uid-owner'), { branchId: 'b2' }));
  await assertSucceeds(setDoc(doc(o, 'branch_members/uid-new'), { branchId: 'b2', role: 'cashier', name: 'Ali', approvedBy: 'uid-owner', approvedAt: 5 }));
  // pehle se maujood member badal nahi sakta (update band)
  await assertFails(setDoc(doc(o, 'branch_members/uid-new'), { branchId: 'b1', role: 'admin' }));
  await assertSucceeds(deleteDoc(doc(o, 'join_requests/uid-new')));
  await assertSucceeds(getDocs(collection(o, 'branch_members')));
});

test('owner: staff ka phone hata sake, maalik ka nahi; staff kuch na kar sake', async () => {
  const o = as('uid-owner');
  await assertFails(deleteDoc(doc(o, 'branch_members/uid-owner')));
  await assertSucceeds(deleteDoc(doc(o, 'branch_members/uid-b3')));
  const s = as('uid-b1');
  await assertFails(setDoc(doc(s, 'branch_members/uid-x'), { branchId: 'b1' }));
  await assertFails(deleteDoc(doc(s, 'branch_members/uid-b2')));
  await assertFails(getDocs(collection(s, 'branch_members')));
  // owner: "true" (string) wala maalik nahi
  await assertFails(setDoc(doc(as('uid-fake'), 'branch_members/uid-y'), { branchId: 'b2' }));
});
