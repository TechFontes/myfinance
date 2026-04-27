# Vault Pierre Sync — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Popular o MySQL do MyFinance com os dados do vault Jarvis (Pierre + faturas PDF), permitindo que a UI Next.js sirva como dashboard read-only para o Carlos.

**Architecture:** One-way push do vault para o MySQL. Migration adiciona `externalId` em `Account`, `CreditCard`, `Transaction` para idempotência. Worker `myfinance-push.cjs` em jarvis-claude lê os JSONs do vault e faz upsert via `mysql2` direto (sem acoplar Prisma client do MyFinance). Bootstrap cria User Carlos. Push é encadeado no fim de `pierre-sync.cjs`.

**Tech Stack:** MySQL 8 + Prisma 6 (MyFinance), Node CJS + mysql2 + bcryptjs (worker), Vitest 3 (testes MyFinance), Node assert + fixtures (testes worker).

**Spec:** `docs/superpowers/specs/2026-04-27-vault-pierre-sync-design.md`

---

## File Structure

### MyFinance (`C:/projetos/myfinance`)
- **Modify:** `prisma/schema.prisma` — adicionar `externalId String? @unique` em `Account`, `CreditCard`, `Transaction`
- **Create:** `prisma/migrations/<ts>_add_external_id/migration.sql` — gerada via `prisma migrate dev`
- **No code/UI changes** — banco populado já alimenta a UI existente

### jarvis-claude (`C:/projetos/jarvis-claude/scripts/finance-sync`)
- **Modify:** `package.json` — adicionar deps `mysql2` + `bcryptjs`, adicionar scripts `bootstrap` e `push`
- **Create:** `lib/myfinance-db.cjs` — abre pool mysql2 a partir de `MYFINANCE_DATABASE_URL`
- **Create:** `lib/myfinance-mappers.cjs` — funções puras Pierre→MyFinance (testáveis)
- **Create:** `myfinance-bootstrap.cjs` — cria/garante User Carlos
- **Create:** `myfinance-push.cjs` — lê JSONs do vault e faz upsert no MySQL
- **Create:** `tests/myfinance-mappers.test.cjs` — unit tests dos mappers (Node assert, sem framework)
- **Create:** `tests/fixtures/sample-transactions.json` — 5 transações sintéticas (BANK CREDIT, BANK DEBIT, CARD, sem-categoria, edge cases)
- **Create:** `tests/fixtures/sample-accounts.json` — 1 BANK + 1 CREDIT
- **Modify:** `pierre-sync.cjs` — chamar `myfinance-push.cjs` no fim (try/catch, falha não invalida sync)

---

## Task 1: Adicionar `externalId` ao schema Prisma

**Files:**
- Modify: `C:/projetos/myfinance/prisma/schema.prisma` (Account, CreditCard, Transaction)
- Create: `C:/projetos/myfinance/prisma/migrations/<ts>_add_external_id/migration.sql` (auto-gerada)

- [ ] **Step 1: Editar schema.prisma**

Em `model Account` (linhas 98-117), adicionar logo após `id`:
```prisma
  externalId     String?         @unique
```

Em `model CreditCard` (linhas 143-159), adicionar logo após `id`:
```prisma
  externalId     String?         @unique
```

Em `model Transaction` (linhas 182-210), adicionar logo após `id`:
```prisma
  externalId      String?           @unique
```

- [ ] **Step 2: Gerar migration**

```bash
cd C:/projetos/myfinance
npx prisma migrate dev --name add_external_id
```

Expected: `Database schema is in sync. Generated Prisma Client.` Migration aparece em `prisma/migrations/<timestamp>_add_external_id/`.

- [ ] **Step 3: Verificar status**

```bash
npx prisma migrate status
```

Expected: `Database schema is up to date!`

- [ ] **Step 4: Rodar suite de testes para garantir zero regressão**

```bash
yarn test
```

Expected: 0 falhas (mesmo número de testes de antes).

- [ ] **Step 5: Lint + build**

```bash
yarn lint && yarn build
```

Expected: ambos passam.

- [ ] **Step 6: Commit**

```bash
cd C:/projetos/myfinance
git add prisma/schema.prisma prisma/migrations/
git commit -m "feat(schema): add externalId to Account, CreditCard, Transaction for vault sync"
```

---

## Task 2: Bootstrap deps do worker (jarvis-claude)

**Files:**
- Modify: `C:/projetos/jarvis-claude/scripts/finance-sync/package.json`

- [ ] **Step 1: Editar package.json**

Substituir o conteúdo por:
```json
{
  "name": "jarvis-finance-sync",
  "version": "0.3.0",
  "description": "Worker que sincroniza Open Finance (Pierre Finance API) para o vault Jarvis e empurra para MyFinance",
  "private": true,
  "type": "commonjs",
  "scripts": {
    "sync": "node pierre-sync.cjs",
    "import-csv": "node csv-import.cjs",
    "categorize": "node categorize.cjs",
    "bootstrap": "node myfinance-bootstrap.cjs",
    "push": "node myfinance-push.cjs",
    "test": "node --test tests/"
  },
  "dependencies": {
    "bcryptjs": "^2.4.3",
    "csv-parse": "^5.5.6",
    "mysql2": "^3.11.0",
    "ofx-js": "^0.2.0",
    "yaml": "^2.5.0"
  }
}
```

- [ ] **Step 2: Instalar deps**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
npm install
```

Expected: `added X packages` sem erros.

- [ ] **Step 3: Smoke test mysql2**

```bash
node -e "const m = require('mysql2/promise'); console.log('mysql2 ok:', typeof m.createPool);"
```

Expected: `mysql2 ok: function`

- [ ] **Step 4: Smoke test bcryptjs**

```bash
node -e "const b = require('bcryptjs'); console.log('bcryptjs ok:', b.hashSync('x', 4).length > 0);"
```

Expected: `bcryptjs ok: true`

- [ ] **Step 5: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/package.json scripts/finance-sync/package-lock.json
git commit -m "feat(finance-sync): add mysql2 + bcryptjs for myfinance push"
```

---

## Task 3: `lib/myfinance-db.cjs` — pool de conexão

**Files:**
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/lib/myfinance-db.cjs`

- [ ] **Step 1: Criar arquivo**

```javascript
const mysql = require('mysql2/promise');

function buildPool() {
  const url = process.env.MYFINANCE_DATABASE_URL;
  if (!url) {
    throw new Error('MYFINANCE_DATABASE_URL não definido');
  }
  return mysql.createPool({
    uri: url,
    connectionLimit: 5,
    waitForConnections: true,
    timezone: 'Z',
    decimalNumbers: false,
  });
}

async function withPool(fn) {
  const pool = buildPool();
  try {
    return await fn(pool);
  } finally {
    await pool.end();
  }
}

module.exports = { buildPool, withPool };
```

- [ ] **Step 2: Smoke test conexão (manual, não automatizado)**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node -e "
const { withPool } = require('./lib/myfinance-db.cjs');
withPool(async (p) => {
  const [rows] = await p.query('SELECT 1+1 AS r');
  console.log('db ok:', rows[0].r);
}).catch(e => { console.error('FAIL:', e.message); process.exit(1); });
"
```

Expected: `db ok: 2`. Se falhar com timeout, banco está offline — abortar e investigar.

- [ ] **Step 3: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/lib/myfinance-db.cjs
git commit -m "feat(finance-sync): add mysql pool helper for myfinance"
```

---

## Task 4: Fixtures de teste

**Files:**
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/tests/fixtures/sample-accounts.json`
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/tests/fixtures/sample-transactions.json`

- [ ] **Step 1: Criar fixture de accounts**

Path: `tests/fixtures/sample-accounts.json`

```json
[
  {
    "id": "bank-uuid-1",
    "itemId": "item-1",
    "bankConnector": "Itaú",
    "type": "BANK",
    "subtype": "CHECKING_ACCOUNT",
    "name": "itau",
    "marketingName": "itau (Conta Pré-paga)",
    "customName": null,
    "number": "00029972-0",
    "balance": 323.25,
    "currency": "BRL",
    "owner": "CARLOS DANIEL FONTES FERREIRA",
    "creditData": null,
    "syncedAt": "2026-04-26T22:37:42.857Z",
    "source": "pierre"
  },
  {
    "id": "card-uuid-1",
    "itemId": "item-1",
    "bankConnector": "Itaú",
    "type": "CREDIT",
    "subtype": "CREDIT_CARD",
    "name": "ITAU MULTIPLO MASTERCARD PLAT",
    "marketingName": "Itaú Mastercard Platinum",
    "customName": null,
    "number": "8325",
    "balance": 0,
    "currency": "BRL",
    "owner": "CARLOS DANIEL FONTES FERREIRA",
    "creditData": {
      "brand": "MASTERCARD",
      "level": "PLATINUM",
      "creditLimit": 15000,
      "balanceCloseDate": "2026-05-05",
      "balanceDueDate": "2026-05-12"
    },
    "syncedAt": "2026-04-26T22:37:42.857Z",
    "source": "pierre"
  }
]
```

- [ ] **Step 2: Criar fixture de transactions**

Path: `tests/fixtures/sample-transactions.json`

```json
[
  {
    "id": "tx-bank-credit-1",
    "accountId": "bank-uuid-1",
    "date": "2026-04-25",
    "description": "REND PAGO APLIC AUT APR",
    "amount": 0.11,
    "currency": "BRL",
    "type": "CREDIT",
    "category": "investimento",
    "status": "PENDING"
  },
  {
    "id": "tx-bank-debit-1",
    "accountId": "bank-uuid-1",
    "date": "2026-04-20",
    "description": "IFOOD PEDIDO 12345",
    "amount": -45.90,
    "currency": "BRL",
    "type": "DEBIT",
    "category": "delivery",
    "status": "PENDING"
  },
  {
    "id": "tx-bank-no-cat-1",
    "accountId": "bank-uuid-1",
    "date": "2026-04-19",
    "description": "PIX RECEBIDO JOAO",
    "amount": 100.00,
    "currency": "BRL",
    "type": "CREDIT",
    "category": null,
    "status": "PENDING"
  },
  {
    "id": "tx-card-1",
    "creditCardId": "card-uuid-1",
    "date": "2026-04-15",
    "description": "AMAZON COMPRA",
    "amount": -120.00,
    "currency": "BRL",
    "type": "DEBIT",
    "category": "compras",
    "status": "PENDING"
  },
  {
    "id": "tx-card-2",
    "creditCardId": "card-uuid-1",
    "date": "2026-04-10",
    "description": "NETFLIX",
    "amount": -55.90,
    "currency": "BRL",
    "type": "DEBIT",
    "category": "lazer",
    "status": "PENDING"
  }
]
```

- [ ] **Step 3: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/tests/fixtures/
git commit -m "test(finance-sync): add fixtures for myfinance mappers"
```

---

## Task 5: `lib/myfinance-mappers.cjs` — TDD test primeiro

**Files:**
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/tests/myfinance-mappers.test.cjs`
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/lib/myfinance-mappers.cjs`

- [ ] **Step 1: Escrever test failing**

Path: `tests/myfinance-mappers.test.cjs`

```javascript
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('path');
const {
  mapAccount,
  mapCreditCard,
  mapBankTransaction,
  mapCardTransaction,
  extractCategoryNames,
  inferCategoryType,
  computeInvoicePeriod,
  hashCardTxId,
} = require('../lib/myfinance-mappers.cjs');

const accs = require('./fixtures/sample-accounts.json');
const txs = require('./fixtures/sample-transactions.json');

test('mapAccount mapeia BANK → Account', () => {
  const bank = accs.find(a => a.type === 'BANK');
  const out = mapAccount(bank, 'user-carlos');
  assert.equal(out.externalId, 'bank-uuid-1');
  assert.equal(out.userId, 'user-carlos');
  assert.equal(out.name, 'itau');
  assert.equal(out.type, 'BANK');
  assert.equal(out.institution, 'Itaú');
  assert.equal(out.initialBalance, '0.00');
  assert.equal(out.active, 1);
});

test('mapCreditCard mapeia CREDIT → CreditCard com closeDay/dueDay', () => {
  const card = accs.find(a => a.type === 'CREDIT');
  const out = mapCreditCard(card, 'user-carlos');
  assert.equal(out.externalId, 'card-uuid-1');
  assert.equal(out.name, 'Itaú Mastercard Platinum');
  assert.equal(out.limit, '15000.00');
  assert.equal(out.closeDay, 5);
  assert.equal(out.dueDay, 12);
  assert.equal(out.active, 1);
});

test('mapCreditCard usa fallback quando creditData ausente', () => {
  const card = { id: 'x', type: 'CREDIT', name: 'Cartão', creditData: null };
  const out = mapCreditCard(card, 'u');
  assert.equal(out.closeDay, 1);
  assert.equal(out.dueDay, 10);
  assert.equal(out.limit, '0.00');
});

test('mapBankTransaction CREDIT → INCOME, valor absoluto, status PAID', () => {
  const tx = txs.find(t => t.id === 'tx-bank-credit-1');
  const out = mapBankTransaction(tx, 'user-carlos', 42, 7);
  assert.equal(out.externalId, 'tx-bank-credit-1');
  assert.equal(out.userId, 'user-carlos');
  assert.equal(out.type, 'INCOME');
  assert.equal(out.accountId, 42);
  assert.equal(out.creditCardId, null);
  assert.equal(out.invoiceId, null);
  assert.equal(out.categoryId, 7);
  assert.equal(out.value, '0.11');
  assert.equal(out.description, 'REND PAGO APLIC AUT APR');
  assert.equal(out.status, 'PAID');
});

test('mapBankTransaction DEBIT → EXPENSE', () => {
  const tx = txs.find(t => t.id === 'tx-bank-debit-1');
  const out = mapBankTransaction(tx, 'u', 1, 2);
  assert.equal(out.type, 'EXPENSE');
  assert.equal(out.value, '45.90');
});

test('mapCardTransaction usa creditCardId+invoiceId, accountId=null', () => {
  const tx = txs.find(t => t.id === 'tx-card-1');
  const out = mapCardTransaction(tx, 'u', 9, 100, 3);
  assert.equal(out.accountId, null);
  assert.equal(out.creditCardId, 9);
  assert.equal(out.invoiceId, 100);
  assert.equal(out.categoryId, 3);
  assert.equal(out.type, 'EXPENSE');
  assert.equal(out.value, '120.00');
});

test('extractCategoryNames retorna unique + sem-categoria para nulls', () => {
  const names = extractCategoryNames(txs);
  assert.ok(names.includes('investimento'));
  assert.ok(names.includes('delivery'));
  assert.ok(names.includes('compras'));
  assert.ok(names.includes('lazer'));
  assert.ok(names.includes('sem-categoria'));
  assert.equal(new Set(names).size, names.length);
});

test('inferCategoryType maioria CREDIT → INCOME, senão EXPENSE', () => {
  assert.equal(inferCategoryType('investimento', txs), 'INCOME');
  assert.equal(inferCategoryType('delivery', txs), 'EXPENSE');
  assert.equal(inferCategoryType('compras', txs), 'EXPENSE');
});

test('computeInvoicePeriod retorna {month, year} a partir de date', () => {
  assert.deepEqual(computeInvoicePeriod('2026-04-15'), { month: 4, year: 2026 });
  assert.deepEqual(computeInvoicePeriod('2026-12-31'), { month: 12, year: 2026 });
});

test('hashCardTxId é determinístico', () => {
  const a = hashCardTxId('card-1', 4, 2026, 'AMAZON', '120.00');
  const b = hashCardTxId('card-1', 4, 2026, 'AMAZON', '120.00');
  const c = hashCardTxId('card-1', 4, 2026, 'AMAZON', '121.00');
  assert.equal(a, b);
  assert.notEqual(a, c);
  assert.equal(a.length, 32); // md5 hex
});
```

- [ ] **Step 2: Rodar e ver falhar**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
npm test
```

Expected: FAIL `Cannot find module '../lib/myfinance-mappers.cjs'`

- [ ] **Step 3: Implementar mappers**

Path: `lib/myfinance-mappers.cjs`

```javascript
const crypto = require('crypto');

function decimal(n) {
  return Number(n || 0).toFixed(2);
}

function dayFromIso(iso) {
  if (!iso) return null;
  const d = new Date(iso);
  if (isNaN(d.getTime())) return null;
  return d.getUTCDate();
}

function mapAccount(pierreAcc, userId) {
  return {
    externalId: pierreAcc.id,
    userId,
    name: pierreAcc.customName || pierreAcc.name,
    type: 'BANK',
    initialBalance: '0.00',
    institution: pierreAcc.bankConnector || null,
    color: null,
    icon: null,
    active: 1,
  };
}

function mapCreditCard(pierreAcc, userId) {
  const cd = pierreAcc.creditData || {};
  return {
    externalId: pierreAcc.id,
    userId,
    name: pierreAcc.marketingName || pierreAcc.name,
    limit: decimal(cd.creditLimit),
    closeDay: dayFromIso(cd.balanceCloseDate) || 1,
    dueDay: dayFromIso(cd.balanceDueDate) || 10,
    color: null,
    icon: null,
    active: 1,
  };
}

function txTypeFromPierre(tx) {
  return tx.type === 'CREDIT' ? 'INCOME' : 'EXPENSE';
}

function mapBankTransaction(tx, userId, accountDbId, categoryDbId) {
  return {
    externalId: tx.id,
    userId,
    type: txTypeFromPierre(tx),
    accountId: accountDbId,
    creditCardId: null,
    invoiceId: null,
    categoryId: categoryDbId,
    description: tx.description,
    value: decimal(Math.abs(tx.amount)),
    competenceDate: tx.date,
    dueDate: tx.date,
    paidAt: tx.date,
    status: 'PAID',
    fixed: 0,
  };
}

function hashCardTxId(cardExternalId, month, year, description, value) {
  const h = crypto.createHash('md5');
  h.update(`${cardExternalId}|${year}-${month}|${description}|${value}`);
  return h.digest('hex');
}

function mapCardTransaction(tx, userId, cardDbId, invoiceDbId, categoryDbId) {
  const value = decimal(Math.abs(tx.amount));
  const period = computeInvoicePeriod(tx.date);
  return {
    externalId: tx.id || hashCardTxId(tx.creditCardId, period.month, period.year, tx.description, value),
    userId,
    type: txTypeFromPierre(tx),
    accountId: null,
    creditCardId: cardDbId,
    invoiceId: invoiceDbId,
    categoryId: categoryDbId,
    description: tx.description,
    value,
    competenceDate: tx.date,
    dueDate: tx.date,
    paidAt: tx.date,
    status: 'PAID',
    fixed: 0,
  };
}

function extractCategoryNames(txs) {
  const set = new Set();
  for (const tx of txs) {
    set.add(tx.category && tx.category.trim() ? tx.category.trim() : 'sem-categoria');
  }
  return [...set];
}

function inferCategoryType(name, txs) {
  let credits = 0;
  let debits = 0;
  for (const tx of txs) {
    const cat = tx.category && tx.category.trim() ? tx.category.trim() : 'sem-categoria';
    if (cat !== name) continue;
    if (tx.type === 'CREDIT') credits++;
    else debits++;
  }
  return credits > debits ? 'INCOME' : 'EXPENSE';
}

function computeInvoicePeriod(dateIso) {
  const d = new Date(dateIso);
  return { month: d.getUTCMonth() + 1, year: d.getUTCFullYear() };
}

module.exports = {
  mapAccount,
  mapCreditCard,
  mapBankTransaction,
  mapCardTransaction,
  extractCategoryNames,
  inferCategoryType,
  computeInvoicePeriod,
  hashCardTxId,
};
```

- [ ] **Step 4: Rodar e ver passar**

```bash
npm test
```

Expected: `# pass 11` (11 testes passando, 0 falha).

- [ ] **Step 5: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/lib/myfinance-mappers.cjs scripts/finance-sync/tests/
git commit -m "feat(finance-sync): pure mappers Pierre → MyFinance with tests"
```

---

## Task 6: Bootstrap script (User Carlos)

**Files:**
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/myfinance-bootstrap.cjs`

- [ ] **Step 1: Implementar bootstrap**

```javascript
#!/usr/bin/env node
const bcrypt = require('bcryptjs');
const { withPool } = require('./lib/myfinance-db.cjs');
const crypto = require('crypto');

const EMAIL = process.env.MYFINANCE_USER_EMAIL || 'tec.fontes1@gmail.com';
const NAME = process.env.MYFINANCE_USER_NAME || 'Carlos';

async function main() {
  await withPool(async (pool) => {
    const [existing] = await pool.query(
      'SELECT id, email FROM User WHERE email = ? LIMIT 1',
      [EMAIL]
    );
    if (existing.length > 0) {
      console.log(`User ${EMAIL} já existe (id=${existing[0].id}). Skip.`);
      return;
    }

    const id = crypto.randomUUID();
    const placeholderPwd = bcrypt.hashSync(crypto.randomBytes(24).toString('hex'), 10);

    await pool.query(
      `INSERT INTO User (id, name, email, password, role, tokenVersion, createdAt, updatedAt)
       VALUES (?, ?, ?, ?, 'USER', 0, NOW(3), NOW(3))`,
      [id, NAME, EMAIL, placeholderPwd]
    );

    console.log(`✓ User Carlos criado (id=${id}, email=${EMAIL})`);
    console.log('');
    console.log('  ⚠ Senha é placeholder aleatório. Use o fluxo de reset do MyFinance');
    console.log('    para definir uma senha real antes de logar.');
  });
}

main().catch((e) => {
  console.error('Bootstrap failed:', e.message);
  process.exit(1);
});
```

- [ ] **Step 2: Rodar bootstrap (real, contra DB)**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-bootstrap.cjs
```

Expected: `✓ User Carlos criado (id=<uuid>, email=tec.fontes1@gmail.com)` + warning sobre senha.

- [ ] **Step 3: Rodar de novo para confirmar idempotência**

```bash
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-bootstrap.cjs
```

Expected: `User tec.fontes1@gmail.com já existe (id=<uuid>). Skip.`

- [ ] **Step 4: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/myfinance-bootstrap.cjs
git commit -m "feat(finance-sync): bootstrap script ensures Carlos user in MyFinance"
```

---

## Task 7: Worker `myfinance-push.cjs` — primeiro: upsert categorias e contas

**Files:**
- Create: `C:/projetos/jarvis-claude/scripts/finance-sync/myfinance-push.cjs`

- [ ] **Step 1: Implementar shell + upsert de User/Categorias/Contas/Cartões**

```javascript
#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const { withPool } = require('./lib/myfinance-db.cjs');
const M = require('./lib/myfinance-mappers.cjs');

const VAULT = process.env.JARVIS_VAULT || 'C:/cofre-obisidian-vault/jarvis';
const DATA_DIR = path.join(VAULT, '07-financas/data');
const TX_FILE = path.join(DATA_DIR, 'transactions.json');
const ACC_FILE = path.join(DATA_DIR, 'accounts.json');
const EMAIL = process.env.MYFINANCE_USER_EMAIL || 'tec.fontes1@gmail.com';

const argv = process.argv.slice(2);
const flag = (n) => argv.includes(`--${n}`);
const FULL = flag('full');
const QUIET = flag('quiet');
const log = (...a) => { if (!QUIET) console.log(...a); };

function readJson(file) {
  if (!fs.existsSync(file)) throw new Error(`não encontrado: ${file}`);
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

async function getUserId(pool) {
  const [rows] = await pool.query('SELECT id FROM User WHERE email = ? LIMIT 1', [EMAIL]);
  if (rows.length === 0) {
    throw new Error(`User ${EMAIL} não existe. Rode myfinance-bootstrap.cjs primeiro.`);
  }
  return rows[0].id;
}

async function upsertCategories(pool, userId, txs) {
  const names = M.extractCategoryNames(txs);
  const map = new Map();
  for (const name of names) {
    const type = M.inferCategoryType(name, txs);
    const [existing] = await pool.query(
      'SELECT id FROM Category WHERE userId = ? AND name = ? LIMIT 1',
      [userId, name]
    );
    if (existing.length > 0) {
      map.set(name, existing[0].id);
      continue;
    }
    const [res] = await pool.query(
      `INSERT INTO Category (userId, name, type, active, createdAt, updatedAt)
       VALUES (?, ?, ?, 1, NOW(3), NOW(3))`,
      [userId, name, type]
    );
    map.set(name, res.insertId);
  }
  return map;
}

async function upsertAccounts(pool, userId, accs) {
  const map = new Map();
  for (const acc of accs.filter(a => a.type === 'BANK')) {
    const data = M.mapAccount(acc, userId);
    const [existing] = await pool.query(
      'SELECT id FROM Account WHERE externalId = ? LIMIT 1',
      [data.externalId]
    );
    if (existing.length > 0) {
      await pool.query(
        `UPDATE Account SET name=?, institution=?, updatedAt=NOW(3) WHERE id=?`,
        [data.name, data.institution, existing[0].id]
      );
      map.set(data.externalId, existing[0].id);
    } else {
      const [res] = await pool.query(
        `INSERT INTO Account (externalId, userId, name, type, initialBalance, institution, active, createdAt, updatedAt)
         VALUES (?, ?, ?, ?, ?, ?, 1, NOW(3), NOW(3))`,
        [data.externalId, data.userId, data.name, data.type, data.initialBalance, data.institution]
      );
      map.set(data.externalId, res.insertId);
    }
  }
  return map;
}

async function upsertCreditCards(pool, userId, accs) {
  const map = new Map();
  for (const acc of accs.filter(a => a.type === 'CREDIT')) {
    const data = M.mapCreditCard(acc, userId);
    const [existing] = await pool.query(
      'SELECT id FROM CreditCard WHERE externalId = ? LIMIT 1',
      [data.externalId]
    );
    if (existing.length > 0) {
      await pool.query(
        `UPDATE CreditCard SET name=?, \`limit\`=?, closeDay=?, dueDay=? WHERE id=?`,
        [data.name, data.limit, data.closeDay, data.dueDay, existing[0].id]
      );
      map.set(data.externalId, existing[0].id);
    } else {
      const [res] = await pool.query(
        `INSERT INTO CreditCard (externalId, userId, name, \`limit\`, closeDay, dueDay, active, createdAt)
         VALUES (?, ?, ?, ?, ?, ?, 1, NOW(3))`,
        [data.externalId, data.userId, data.name, data.limit, data.closeDay, data.dueDay]
      );
      map.set(data.externalId, res.insertId);
    }
  }
  return map;
}

async function main() {
  const accs = readJson(ACC_FILE);
  const txs = readJson(TX_FILE);
  log(`Vault: ${accs.length} accounts, ${txs.length} transactions`);

  await withPool(async (pool) => {
    const userId = await getUserId(pool);
    log(`User: ${EMAIL} (${userId})`);

    const categoryMap = await upsertCategories(pool, userId, txs);
    log(`Categorias: ${categoryMap.size}`);

    const accountMap = await upsertAccounts(pool, userId, accs);
    log(`Contas (BANK): ${accountMap.size}`);

    const cardMap = await upsertCreditCards(pool, userId, accs);
    log(`Cartões (CREDIT): ${cardMap.size}`);

    // Transactions + Invoices vêm na próxima task
    log('--- Task 7: parou aqui (transactions na Task 8) ---');
  });
}

main().catch((e) => {
  console.error('Push failed:', e.message);
  process.exit(1);
});
```

- [ ] **Step 2: Smoke test contra DB real**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-push.cjs
```

Expected output (números podem variar):
```
Vault: 2 accounts, 669 transactions
User: tec.fontes1@gmail.com (<uuid>)
Categorias: <N>
Contas (BANK): 1
Cartões (CREDIT): 1
--- Task 7: parou aqui (transactions na Task 8) ---
```

- [ ] **Step 3: Verificar no banco**

```bash
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node -e "
const { withPool } = require('./lib/myfinance-db.cjs');
withPool(async p => {
  const [a] = await p.query('SELECT COUNT(*) c FROM Account');
  const [c] = await p.query('SELECT COUNT(*) c FROM CreditCard');
  const [cat] = await p.query('SELECT COUNT(*) c FROM Category');
  console.log({ accounts: a[0].c, cards: c[0].c, categories: cat[0].c });
});
"
```

Expected: contagens > 0 e estáveis.

- [ ] **Step 4: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/myfinance-push.cjs
git commit -m "feat(finance-sync): worker upserts user/categories/accounts/cards into MyFinance"
```

---

## Task 8: Worker — transações bancárias e de cartão + invoices

**Files:**
- Modify: `C:/projetos/jarvis-claude/scripts/finance-sync/myfinance-push.cjs`

- [ ] **Step 1: Adicionar helpers de invoice e transaction**

Antes de `async function main()`, adicionar:

```javascript
function dueDateFromInvoice(year, month, dueDay) {
  // dueDate cai no mês seguinte ao competência
  const d = new Date(Date.UTC(year, month, dueDay)); // month aqui é 0-indexed do próximo mês
  return d.toISOString().slice(0, 10);
}

async function ensureInvoice(pool, cardDbId, cardExternalId, accs, year, month) {
  const [existing] = await pool.query(
    'SELECT id FROM Invoice WHERE creditCardId = ? AND year = ? AND month = ? LIMIT 1',
    [cardDbId, year, month]
  );
  if (existing.length > 0) return existing[0].id;

  const card = accs.find(a => a.id === cardExternalId);
  const dueDay = M.mapCreditCard(card, '').dueDay;
  const due = dueDateFromInvoice(year, month, dueDay);
  const status = new Date(due) < new Date() ? 'PAID' : 'OPEN';

  const [res] = await pool.query(
    `INSERT INTO Invoice (creditCardId, month, year, status, total, dueDate, createdAt, updatedAt)
     VALUES (?, ?, ?, ?, '0.00', ?, NOW(3), NOW(3))`,
    [cardDbId, month, year, status, due]
  );
  return res.insertId;
}

async function upsertTransaction(pool, data) {
  const [existing] = await pool.query(
    'SELECT id FROM Transaction WHERE externalId = ? LIMIT 1',
    [data.externalId]
  );
  if (existing.length > 0) {
    await pool.query(
      `UPDATE Transaction SET
         type=?, accountId=?, creditCardId=?, invoiceId=?, categoryId=?,
         description=?, value=?, competenceDate=?, dueDate=?, paidAt=?, status=?,
         updatedAt=NOW(3)
       WHERE id=?`,
      [
        data.type, data.accountId, data.creditCardId, data.invoiceId, data.categoryId,
        data.description, data.value, data.competenceDate, data.dueDate, data.paidAt, data.status,
        existing[0].id,
      ]
    );
    return { id: existing[0].id, action: 'updated' };
  }
  const [res] = await pool.query(
    `INSERT INTO Transaction
       (externalId, userId, type, accountId, creditCardId, invoiceId, categoryId,
        description, value, competenceDate, dueDate, paidAt, status, fixed, createdAt, updatedAt)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NOW(3), NOW(3))`,
    [
      data.externalId, data.userId, data.type, data.accountId, data.creditCardId,
      data.invoiceId, data.categoryId, data.description, data.value,
      data.competenceDate, data.dueDate, data.paidAt, data.status, data.fixed,
    ]
  );
  return { id: res.insertId, action: 'created' };
}

async function recomputeInvoiceTotals(pool, invoiceIds) {
  for (const id of invoiceIds) {
    await pool.query(
      `UPDATE Invoice SET total = (
         SELECT COALESCE(SUM(value), 0) FROM Transaction WHERE invoiceId = ?
       ) WHERE id = ?`,
      [id, id]
    );
  }
}
```

- [ ] **Step 2: Substituir o stub final dentro de `main()`**

Trocar o trecho:
```javascript
    // Transactions + Invoices vêm na próxima task
    log('--- Task 7: parou aqui (transactions na Task 8) ---');
```

por:
```javascript
    let created = 0, updated = 0, skipped = 0;
    const touchedInvoices = new Set();

    for (const tx of txs) {
      const catName = tx.category && tx.category.trim() ? tx.category.trim() : 'sem-categoria';
      const categoryId = categoryMap.get(catName);
      if (!categoryId) { skipped++; continue; }

      if (tx.creditCardId) {
        const cardDbId = cardMap.get(tx.creditCardId);
        if (!cardDbId) { skipped++; continue; }
        const period = M.computeInvoicePeriod(tx.date);
        const invoiceId = await ensureInvoice(pool, cardDbId, tx.creditCardId, accs, period.year, period.month);
        touchedInvoices.add(invoiceId);
        const data = M.mapCardTransaction(tx, userId, cardDbId, invoiceId, categoryId);
        const r = await upsertTransaction(pool, data);
        if (r.action === 'created') created++; else updated++;
      } else if (tx.accountId) {
        const accDbId = accountMap.get(tx.accountId);
        if (!accDbId) { skipped++; continue; }
        const data = M.mapBankTransaction(tx, userId, accDbId, categoryId);
        const r = await upsertTransaction(pool, data);
        if (r.action === 'created') created++; else updated++;
      } else {
        skipped++;
      }
    }

    log(`Transações: created=${created} updated=${updated} skipped=${skipped}`);

    if (touchedInvoices.size > 0) {
      await recomputeInvoiceTotals(pool, [...touchedInvoices]);
      log(`Invoices recalculadas: ${touchedInvoices.size}`);
    }

    log('✓ Push completo');
```

- [ ] **Step 3: Rodar push completo**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-push.cjs
```

Expected (numbers approximate):
```
Vault: 2 accounts, 669 transactions
User: tec.fontes1@gmail.com (<uuid>)
Categorias: ~30
Contas (BANK): 1
Cartões (CREDIT): 1
Transações: created=669 updated=0 skipped=0
Invoices recalculadas: <N>
✓ Push completo
```

- [ ] **Step 4: Re-rodar para confirmar idempotência**

```bash
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-push.cjs
```

Expected: `Transações: created=0 updated=669 skipped=0` (todas existem, foram atualizadas).

- [ ] **Step 5: Sanity check no DB**

```bash
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node -e "
const { withPool } = require('./lib/myfinance-db.cjs');
withPool(async p => {
  const [tx] = await p.query('SELECT COUNT(*) c, type FROM Transaction GROUP BY type');
  const [inv] = await p.query('SELECT COUNT(*) c FROM Invoice');
  console.log({ tx, invoices: inv[0].c });
});
"
```

Expected: counts `INCOME` + `EXPENSE` somam ≈ vault total; invoices > 0.

- [ ] **Step 6: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/myfinance-push.cjs
git commit -m "feat(finance-sync): push transactions + auto-create invoices in MyFinance"
```

---

## Task 9: Encadear push no fim de `pierre-sync.cjs`

**Files:**
- Modify: `C:/projetos/jarvis-claude/scripts/finance-sync/pierre-sync.cjs`

- [ ] **Step 1: Localizar fim de execução**

```bash
grep -n "process.exit\|main()\|^}" C:/projetos/jarvis-claude/scripts/finance-sync/pierre-sync.cjs | tail -20
```

Identificar o ponto após o `writeJson(TX_FILE, ...)` ou final de `async function main()`.

- [ ] **Step 2: Adicionar invocação opcional do push**

Antes de `process.exit(0)` (ou no fim de `main()` antes do return), adicionar:

```javascript
// Push para MyFinance (opcional, controlado por env var)
if (process.env.MYFINANCE_DATABASE_URL && !flag('skip-myfinance')) {
  try {
    log('→ Empurrando para MyFinance…');
    const { spawnSync } = require('child_process');
    const r = spawnSync('node', [path.join(__dirname, 'myfinance-push.cjs'), QUIET ? '--quiet' : ''].filter(Boolean), {
      stdio: 'inherit',
      env: process.env,
    });
    if (r.status !== 0) {
      console.error('⚠ Push MyFinance falhou (sync Pierre permanece válido)');
    }
  } catch (e) {
    console.error('⚠ Push MyFinance erro:', e.message);
  }
}
```

- [ ] **Step 3: Rodar pierre-sync com a env var**

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node pierre-sync.cjs --skip-refresh
```

Expected: sync Pierre roda + log `→ Empurrando para MyFinance…` + `✓ Push completo`.

- [ ] **Step 4: Rodar sem a env var (sanity)**

```bash
node pierre-sync.cjs --skip-refresh
```

Expected: sync Pierre roda normalmente, sem tentar empurrar (silencioso).

- [ ] **Step 5: Commit**

```bash
cd C:/projetos/jarvis-claude
git add scripts/finance-sync/pierre-sync.cjs
git commit -m "feat(finance-sync): chain MyFinance push after Pierre sync (opt-in via env)"
```

---

## Task 10: Smoke test de UI MyFinance

**Files:** nenhum (validação manual)

- [ ] **Step 1: Resetar senha do user Carlos**

Opção mais simples: atualizar direto no DB com bcrypt local.

```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node -e "
const bcrypt = require('bcryptjs');
const { withPool } = require('./lib/myfinance-db.cjs');
const NEW_PWD = 'TrocarDepois!2026';
withPool(async p => {
  const hash = bcrypt.hashSync(NEW_PWD, 10);
  await p.query('UPDATE User SET password=?, tokenVersion=tokenVersion+1, updatedAt=NOW(3) WHERE email=?', [hash, 'tec.fontes1@gmail.com']);
  console.log('Senha resetada para:', NEW_PWD);
});
"
```

Expected: `Senha resetada para: TrocarDepois!2026`. Anotar para usar no login.

- [ ] **Step 2: Subir MyFinance localmente**

```bash
cd C:/projetos/myfinance
yarn dev
```

Expected: `Local: http://localhost:3000` em poucos segundos, sem erros de Prisma.

- [ ] **Step 3: Login + dashboard**

Abrir `http://localhost:3000/login`, logar com `tec.fontes1@gmail.com` / `TrocarDepois!2026`, navegar para `/dashboard`.

Expected:
- Saldo aparece (calculado das transações PAID)
- Lista de transações renderiza
- Cartão Itaú Mastercard aparece em /dashboard/cards
- Faturas aparecem com totais

Anotar qualquer regressão visual ou de UX no log.

- [ ] **Step 4: Documentar na CLAUDE.md do MyFinance**

Adicionar seção em `C:/projetos/myfinance/CLAUDE.md` no fim:

```markdown
---

## Integração com Vault Jarvis (Carlos)

A partir de 2026-04-27, o user `tec.fontes1@gmail.com` (Carlos) é populado via push do vault Jarvis (`C:/cofre-obisidian-vault/jarvis/07-financas/data/`).

**Worker:** `C:/projetos/jarvis-claude/scripts/finance-sync/myfinance-push.cjs`
**Spec:** `docs/superpowers/specs/2026-04-27-vault-pierre-sync-design.md`
**Plan:** `docs/superpowers/plans/2026-04-27-vault-pierre-sync.md`

**Características:**
- Read-only para esse user — UI exibe, não mutua dados bancários
- Idempotência via `Transaction.externalId`, `Account.externalId`, `CreditCard.externalId`
- Triggered automaticamente após `pierre-sync.cjs` se `MYFINANCE_DATABASE_URL` setado

**Re-sync manual:**
```bash
cd C:/projetos/jarvis-claude/scripts/finance-sync
MYFINANCE_DATABASE_URL="mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance" node myfinance-push.cjs
```
```

- [ ] **Step 5: Commit doc**

```bash
cd C:/projetos/myfinance
git add CLAUDE.md
git commit -m "docs: vault sync integration for Carlos user"
```

---

## Task 11: Wrap-up — atualizar memória persistente

**Files:** Memory system

- [ ] **Step 1: Atualizar memória do projeto vault**

Atualizar `C:/Users/Carlos/.claude/projects/C--cofre-obisidian-vault-jarvis/memory/financas_sistema.md` para registrar a integração com MyFinance (worker, env var, frequência).

- [ ] **Step 2: Atualizar VAULT-INDEX.md se relevante**

Adicionar MyFinance como UI consumidora do vault financeiro em `C:/cofre-obisidian-vault/jarvis/VAULT-INDEX.md` se houver seção pertinente.

- [ ] **Step 3: Verificar gates do MyFinance ainda passam**

```bash
cd C:/projetos/myfinance
yarn test && yarn lint && yarn build
```

Expected: tudo passa.

---

## Self-Review (writing-plans)

**1. Spec coverage:**
- ✅ Worker em jarvis-claude (Task 3, 5, 7, 8)
- ✅ Migration externalId (Task 1)
- ✅ Bootstrap user Carlos (Task 6)
- ✅ Mapeamento BANK/CREDIT/Category/Invoice (Tasks 5, 7, 8)
- ✅ Idempotência por externalId (Task 8 step 4)
- ✅ Encadeamento no pierre-sync (Task 9)
- ✅ Cartão com Invoice auto-criada por mês (Task 8 ensureInvoice)
- ✅ Recompute Invoice.total (Task 8 recomputeInvoiceTotals)
- ✅ Estratégia de testes (Task 5 unit; Task 10 smoke)
- ✅ Error handling: skip silenciosamente em FK ausente; try/catch no pierre-sync (Task 9)

**2. Placeholder scan:** Sem TBD, TODO, "implement later". Cada step tem código ou comando.

**3. Type consistency:** mappers exportados em Task 5 são usados exatamente com mesmos nomes em Task 7/8. `dueDateFromInvoice`, `ensureInvoice`, `upsertTransaction` introduzidos em Task 8 não conflitam.

**Gaps fechados.**

---

## Execution Handoff

Plano salvo em `docs/superpowers/plans/2026-04-27-vault-pierre-sync.md`.
