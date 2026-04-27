# Vault Pierre Sync — Design

**Data:** 2026-04-27
**Autor:** Carlos + Claude (brainstorming)
**Escopo:** Integrar dados financeiros do vault Obsidian (Pierre Finance + faturas PDF) ao banco MySQL do MyFinance, expondo a UI Next.js como dashboard read-only.

---

## Contexto

- **MyFinance** (`C:/projetos/myfinance`) — Next.js 16 + Prisma + MySQL multi-tenant. UI rica, mas banco vazio para o Carlos.
- **Vault Jarvis** (`C:/cofre-obisidian-vault/jarvis/07-financas/`) — fonte primária de dados financeiros pessoais via `pierre-sync.cjs` (Open Finance Brasil) + faturas PDF de Mastercard via `extra-fatura-import.cjs`. 669 transações já capturadas em `transactions.json`.
- **DB target:** `mysql://app:6BDMr3TSjG@177.70.23.227:3306/myfinance`

Carlos quer aproveitar a UI do MyFinance como visualização do seu sistema financeiro pessoal sem reescrever a captura.

---

## Decisões Arquiteturais

| Decisão | Valor | Razão |
|---|---|---|
| Direção do sync | Vault → MyFinance (one-way) | Vault é source-of-truth bruto |
| MyFinance UI | Read-only para dado bancário | Evita conflito; quick-actions ficam para v2 |
| Multi-tenant | User único "Carlos" (`tec.fontes1@gmail.com`) | Simples, multi-tenant fica latente |
| Categorias | Auto-criadas no first sync (flat) | Zero setup manual |
| Cartão de crédito | `Account` Pierre tipo CREDIT → `CreditCard` MyFinance + `Invoice` por mês de competência | Preserva semântica de fatura |
| Idempotência | Campo `externalId` (UUID Pierre) em `Account`, `CreditCard`, `Transaction` | Sem isso, re-sync duplica |
| Frequência | Após cada `pierre-sync.cjs` | Sem cron extra |
| Worker location | `C:/projetos/jarvis-claude/scripts/finance-sync/myfinance-push.cjs` | Perto dos outros workers, fora do repo MyFinance |
| Driver DB | `mysql2` direto (não Prisma client) | Evita acoplamento worker ↔ projeto MyFinance |

---

## Arquitetura

```
Pierre API ─────► pierre-sync.cjs ─────► transactions.json (vault)
extra-fatura ──► extra-fatura-import.cjs ─►        │
                                                   ▼
                                       myfinance-push.cjs (NOVO)
                                                   │
                                                   ▼
                                       MySQL myfinance @ 177.70.23.227
                                                   │
                                                   ▼
                                       Next.js MyFinance UI (read-only)
```

### Componentes

1. **`scripts/finance-sync/myfinance-push.cjs`** (jarvis-claude, novo)
   - Lê `transactions.json`, `accounts.json`, `categories.json` do vault
   - Conecta no MySQL via `mysql2/promise`
   - Upsert idempotente por `externalId`
   - Modos: `--full` (recriar tudo do zero) | default (incremental por `externalId`)
   - Standalone executável + chamado no fim de `pierre-sync.cjs`

2. **Migration MyFinance** (`prisma/migrations/<ts>_add_external_id`)
   - `Account.externalId String? @unique`
   - `CreditCard.externalId String? @unique`
   - `Transaction.externalId String? @unique`
   - Index nos três

3. **Bootstrap script** (`scripts/finance-sync/myfinance-bootstrap.cjs`, jarvis-claude)
   - Cria User "Carlos" com email `tec.fontes1@gmail.com`, role USER, password placeholder bcrypted (só pra validar schema — login vai ser via reset depois)
   - Roda 1x antes do primeiro sync
   - Idempotente (skip se já existe)

---

## Mapeamento de Dados

### User

| Campo MyFinance | Valor |
|---|---|
| `email` | `tec.fontes1@gmail.com` |
| `name` | `Carlos` |
| `role` | `USER` |
| `password` | bcrypt de placeholder; reset depois via fluxo normal |

### Account (BANK)

Pierre `accounts.json` onde `type === "BANK"`:

| MyFinance Account | Pierre |
|---|---|
| `externalId` | `id` (UUID) |
| `userId` | id do Carlos |
| `name` | `customName ?? name` |
| `type` | `BANK` |
| `initialBalance` | `0` (saldo é derivado de transações no MyFinance — Pierre.balance é current, não initial) |
| `institution` | `bankConnector` (ex: "Itaú") |
| `active` | `true` |

### CreditCard

Pierre `accounts.json` onde `type === "CREDIT"`:

| MyFinance CreditCard | Pierre |
|---|---|
| `externalId` | `id` (UUID) |
| `userId` | id do Carlos |
| `name` | `marketingName ?? name` |
| `limit` | `creditData.creditLimit ?? 0` |
| `closeDay` | derivado de `creditData.balanceCloseDate` (dia do mês); fallback `1` se ausente |
| `dueDay` | derivado de `creditData.balanceDueDate` (dia do mês); fallback `10` se ausente |
| `active` | `true` |

### Category

- Após carregar transações do vault, extrair `Set<string>` de `tx.category`
- Para cada categoria não-nula: upsert por `(userId, name)` única
- Tipo determinado por amostragem: maioria `amount > 0` → `INCOME`, senão `EXPENSE`. Empate → `EXPENSE`
- Categoria fallback: `"sem-categoria"` para transações com `category: null`

### Transaction

#### Caso A — Bancária (vault `accountId` aponta para BANK)

| MyFinance Transaction | Pierre |
|---|---|
| `externalId` | `id` (UUID) |
| `userId` | Carlos |
| `type` | `amount > 0` → `INCOME`, senão `EXPENSE` |
| `accountId` | FK pra Account com matching externalId |
| `creditCardId` | `null` |
| `invoiceId` | `null` |
| `categoryId` | FK pra Category resolvida |
| `description` | `description` |
| `value` | `Math.abs(amount)` |
| `competenceDate` | `date` |
| `dueDate` | `date` |
| `paidAt` | `date` |
| `status` | `PAID` (Pierre só retorna transações settled) |

#### Caso B — Cartão (vault tx originada de fatura PDF, `creditCardId` no JSON)

| MyFinance Transaction | Vault |
|---|---|
| `externalId` | hash determinístico de `(creditCardExternalId + competence YYYY-MM + description + value)` |
| `accountId` | `null` |
| `creditCardId` | FK pro CreditCard |
| `invoiceId` | resolver `Invoice` por `(creditCardId, month, year)` — auto-criar se não existir |
| Demais campos | igual Caso A |

### Invoice (auto-criada)

Para cada `(creditCardId, month, year)` único entre transações de cartão:

| Campo | Valor |
|---|---|
| `creditCardId` | FK |
| `month`, `year` | competência |
| `status` | `PAID` se já passou da `dueDate`, senão `OPEN` |
| `total` | sum de transactions.value daquela invoice |
| `dueDate` | calculada: `creditCard.dueDay` do mês seguinte ao competência |

---

## Algoritmo do Worker

```
1. connect MySQL
2. carlosId = ensureUserCarlos()
3. categoryMap = upsertCategories(carlosId, txs)
4. accountMap = upsertAccounts(carlosId, accs filter BANK)
5. cardMap    = upsertCreditCards(carlosId, accs filter CREDIT)
6. para cada tx em transactions.json:
     se tx é cartão (creditCardId presente):
       invoiceId = ensureInvoice(cardMap[ccId], yyyy-mm da tx.date)
       upsertCardTransaction(tx, cardMap, invoiceId, categoryMap)
     senão:
       upsertBankTransaction(tx, accountMap, categoryMap)
7. para cada invoiceId tocado: recompute total = sum(transactions.value)
8. log resumo: {users, accounts, cards, categories, txs created/updated/skipped}
```

---

## Error Handling

| Cenário | Comportamento |
|---|---|
| MySQL offline | Log, exit code 1, vault intacto, retry no próximo sync |
| Categoria string com caracteres exóticos | Sanitize trim+lowercase |
| Tx Pierre sem `accountId` válido | Log warn, skip |
| Tx editada manualmente no MyFinance que tem externalId | Vault wins (UPDATE forçado) — UI é read-only por design |
| Schema drift (campo novo em Pierre) | Worker ignora, não quebra |
| `creditData.balanceCloseDate` null | Usar fallback closeDay=1, dueDay=10 |

---

## Estratégia de Testes

**Worker (jarvis-claude):**
- Unit: mapeadores puros (Pierre tx → MyFinance Transaction shape) — fixture-based
- Integration: subir MySQL temp (testcontainer) ou usar DB de teste, rodar full sync com fixture pequena, asserir contagens

**MyFinance:**
- Migration `add_external_id`: `prisma migrate status` clean
- Schema discipline: `yarn test`, `yarn lint`, `yarn build` precisam passar (gates do projeto)
- Sem mudança de UI necessária — a UI já existe e funciona com dados populados

---

## Gates de Publicação

Conforme `C:/projetos/myfinance/AGENTS.md`:

| Gate | Comando | Critério |
|---|---|---|
| Migration aplicada | `npx prisma migrate dev` | sem drift |
| Testes | `yarn test` | 0 falhas |
| Lint | `yarn lint` | 0 erros |
| Build | `yarn build` | sucesso |
| Bootstrap | `node myfinance-bootstrap.cjs` | user Carlos existe |
| First sync | `node myfinance-push.cjs --full` | contagem ≈ 669 txs |
| UI smoke | login local, dashboard renderiza saldo + transações | visual ok |

---

## Riscos e Mitigações

| Risco | Mitigação |
|---|---|
| Hash determinístico de tx de cartão colide se 2 itens iguais no mesmo mês | Adicionar índice da linha na fatura ao hash |
| `initialBalance=0` faz saldo MyFinance divergir do Pierre | Aceito por v1 — saldo MyFinance é derivado das txs; v2 pode importar opening balance |
| Migration externalId em DB já populado | DB está vazio para Carlos hoje — sem dados de produção a perder |
| `pierre-sync.cjs` chamando worker novo introduz acoplamento | Wrap em try/catch — falha no push não invalida o sync Pierre |
| Senha placeholder do user Carlos | Logar warning em bold no bootstrap, instruir reset via `/api/auth/reset` |

---

## Fora de Escopo (v1)

- Push de mutações MyFinance → Vault (read-only por design)
- Quick actions (settle, pay invoice, cancel) — UI fica desabilitada para tx com externalId
- Goals, Transfers, RecurringRules — vault não tem esses conceitos
- Dashboard de admin
- Multi-user real (só Carlos)
- Importação de saldos iniciais históricos

---

## Próximos Passos

1. Carlos revisa este spec
2. `writing-plans` cria plano de implementação detalhado
3. Execução em duas frentes:
   - **Frente A (myfinance):** migration + ajustes opcionais de UI para indicar "read-only externo"
   - **Frente B (jarvis-claude):** bootstrap + worker push + integração no `pierre-sync.cjs`
