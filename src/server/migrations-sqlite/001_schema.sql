-- The whole schema for SQLite: what the PostgreSQL migrations 001 to 016 (../migrations) add up to.
-- SQLite checks no more than text and whole numbers, so the CHECKs hold the rest:
--   a decimal (money, price, quantity, level) is text with a fixed number of decimals (internal/money writes it);
--     SQL never adds, compares or sorts one, because SQLite would do that in floating point;
--   a date is YYYY-MM-DD; a timestamp is UTC with microseconds, 2026-01-02T03:04:05.000000Z; a yes/no is 1 or 0;
--   JSON is valid JSON text.

-- Small facts about this installation, each a JSON value: the environment it belongs to, the sign-in passphrase's hash, the encrypted key copy.
CREATE TABLE settings (
  key TEXT NOT NULL PRIMARY KEY,
  value TEXT NOT NULL CHECK (json_valid(value))
) STRICT;

-- A bank sign-in at Plaid. The token is encrypted.
CREATE TABLE connections (
  id TEXT NOT NULL PRIMARY KEY,
  institution TEXT NOT NULL,
  token TEXT NOT NULL,
  products TEXT NOT NULL CHECK (json_valid(products)),
  environment TEXT NOT NULL CHECK (environment IN ('sandbox','production')),
  created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  disconnected_at TEXT CHECK (disconnected_at GLOB '????-??-??T??:??:??.??????Z'),
  last_synced TEXT CHECK (last_synced GLOB '????-??-??T??:??:??.??????Z'),
  last_error TEXT,
  consent_expires_at TEXT CHECK (consent_expires_at GLOB '????-??-??T??:??:??.??????Z'),
  transactions_cursor TEXT,
  investments_backfilled_at TEXT CHECK (investments_backfilled_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;

CREATE TABLE accounts (
  id TEXT NOT NULL PRIMARY KEY,
  connection_id TEXT REFERENCES connections(id),
  provider_id TEXT,
  name TEXT NOT NULL,
  institution TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('investment','cash','credit','loan')),
  currency TEXT NOT NULL DEFAULT 'USD',
  mask TEXT,
  included INTEGER NOT NULL DEFAULT 1 CHECK (included IN (0,1)),
  source TEXT NOT NULL,
  last_synced TEXT CHECK (last_synced GLOB '????-??-??T??:??:??.??????Z'),
  last_error TEXT,
  provider_as_of TEXT CHECK (provider_as_of GLOB '????-??-??T??:??:??.??????Z'),
  holdings_as_of TEXT CHECK (date(holdings_as_of) IS holdings_as_of),
  UNIQUE (connection_id,provider_id)
) STRICT;

-- One balance per account and day, the chart's data. holdings_adjustment is the part of current_balance that comes from pricing
-- the holdings at market closes instead of the bank's own prices: the bank's balance is the difference of the two.
CREATE TABLE balance_snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  date TEXT NOT NULL CHECK (date(date) IS date),
  observed_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (observed_at GLOB '????-??-??T??:??:??.??????Z'),
  current_balance TEXT CHECK (current_balance GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  provenance TEXT NOT NULL,
  holdings_adjustment TEXT NOT NULL DEFAULT '0.00000000' CHECK (holdings_adjustment GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  UNIQUE (account_id,date)
) STRICT;
CREATE INDEX balances_account_date ON balance_snapshots(account_id,date DESC);

-- Every balance ever seen, also the earlier ones of the same day. Written by the triggers only.
CREATE TABLE balance_observations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  date TEXT NOT NULL CHECK (date(date) IS date),
  observed_at TEXT NOT NULL CHECK (observed_at GLOB '????-??-??T??:??:??.??????Z'),
  current_balance TEXT CHECK (current_balance GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  provenance TEXT NOT NULL
) STRICT;
CREATE TRIGGER balance_observed_insert AFTER INSERT ON balance_snapshots BEGIN
  INSERT INTO balance_observations(account_id,date,observed_at,current_balance,provenance)
  VALUES (NEW.account_id,NEW.date,NEW.observed_at,NEW.current_balance,NEW.provenance);
END;
CREATE TRIGGER balance_observed_update AFTER UPDATE ON balance_snapshots BEGIN
  INSERT INTO balance_observations(account_id,date,observed_at,current_balance,provenance)
  VALUES (NEW.account_id,NEW.date,NEW.observed_at,NEW.current_balance,NEW.provenance);
END;

CREATE TABLE securities (
  id TEXT NOT NULL PRIMARY KEY,
  symbol TEXT,
  name TEXT NOT NULL,
  asset_class TEXT NOT NULL
) STRICT;

CREATE TABLE holding_snapshots (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  security_id TEXT NOT NULL REFERENCES securities(id),
  date TEXT NOT NULL CHECK (date(date) IS date),
  quantity TEXT CHECK (quantity GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  price TEXT CHECK (price GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  value TEXT CHECK (value GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  cost_basis TEXT CHECK (cost_basis GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  provenance TEXT NOT NULL,
  PRIMARY KEY (account_id,security_id,date)
) STRICT;
CREATE INDEX holdings_account_date ON holding_snapshots(account_id,date DESC);

-- Holdings the owner types in, for an account the provider gives none for. One current list per account.
CREATE TABLE manual_holdings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  symbol TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL,
  asset_class TEXT NOT NULL,
  quantity TEXT NOT NULL CHECK (quantity GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' AND quantity NOT GLOB '-*' AND quantity GLOB '*[1-9]*'),
  price TEXT NOT NULL CHECK (price GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' AND price NOT GLOB '-*'),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (updated_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;
CREATE INDEX manual_holdings_account ON manual_holdings(account_id);

-- Daily closing price per ticker, downloaded on every sync.
CREATE TABLE security_prices (
  symbol TEXT NOT NULL,
  date TEXT NOT NULL CHECK (date(date) IS date),
  close TEXT NOT NULL CHECK (close GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' AND close NOT GLOB '-*' AND close GLOB '*[1-9]*'),
  PRIMARY KEY (symbol,date)
) STRICT;

CREATE TABLE benchmark_observations (
  symbol TEXT NOT NULL,
  date TEXT NOT NULL CHECK (date(date) IS date),
  level TEXT NOT NULL CHECK (level GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  provenance TEXT NOT NULL,
  PRIMARY KEY (symbol,date)
) STRICT;

-- Rebuilt from the balances by ledger.Recompute; never edited.
CREATE TABLE daily_net_worth (
  date TEXT NOT NULL PRIMARY KEY CHECK (date(date) IS date),
  assets TEXT CHECK (assets GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  liabilities TEXT CHECK (liabilities GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  net_worth TEXT CHECK (net_worth GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  missing_accounts INTEGER NOT NULL,
  computed_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (computed_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;

-- Totals from another tracker, for the days before every account has live data.
CREATE TABLE imported_net_worth (
  date TEXT NOT NULL PRIMARY KEY CHECK (date(date) IS date),
  assets TEXT NOT NULL CHECK (assets GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  liabilities TEXT NOT NULL CHECK (liabilities GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  net_worth TEXT NOT NULL CHECK (net_worth GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  source TEXT NOT NULL,
  imported_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (imported_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;

CREATE TABLE sync_runs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  started_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (started_at GLOB '????-??-??T??:??:??.??????Z'),
  finished_at TEXT CHECK (finished_at GLOB '????-??-??T??:??:??.??????Z'),
  status TEXT NOT NULL,
  message TEXT NOT NULL DEFAULT ''
) STRICT;

-- Signed-in devices. Only a hash of the cookie token is stored.
CREATE TABLE sessions (
  token_hash TEXT NOT NULL PRIMARY KEY,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  expires_at TEXT NOT NULL CHECK (expires_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;
CREATE INDEX sessions_expires ON sessions(expires_at);

CREATE TABLE category_groups (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  type TEXT NOT NULL CHECK (type IN ('income','expense','transfer')),
  name TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;
CREATE UNIQUE INDEX category_groups_name ON category_groups(type,lower(name));

-- key is the stable name of a built-in category, null for one the owner made. group_name repeats the group's name.
CREATE TABLE categories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  group_name TEXT NOT NULL DEFAULT 'Other',
  emoji TEXT NOT NULL DEFAULT '',
  key TEXT UNIQUE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  group_id INTEGER REFERENCES category_groups(id)
) STRICT;
CREATE UNIQUE INDEX categories_name ON categories(lower(name));

-- "If a transaction looks like this, give it that category."
CREATE TABLE rules (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  conditions TEXT NOT NULL CHECK (json_valid(conditions)),
  category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  last_applied_at TEXT CHECK (last_applied_at GLOB '????-??-??T??:??:??.??????Z'),
  last_applied_count INTEGER,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (updated_at GLOB '????-??-??T??:??:??.??????Z')
) STRICT;

-- Bank and card transactions. amount has the provider's sign: positive is money out. A sync overwrites the provider's columns
-- and never touches the owner's: user_date, category_id and notes. The category shown is category_id, else rule_category_id,
-- else auto_category_key. removed_at: the provider removed it, so it is hidden and the owner's edits are kept.
CREATE TABLE transactions (
  id TEXT NOT NULL PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  provider_id TEXT,
  source TEXT NOT NULL DEFAULT 'plaid',
  external_id TEXT,
  date TEXT NOT NULL CHECK (date(date) IS date),
  authorized_date TEXT CHECK (date(authorized_date) IS authorized_date),
  amount TEXT NOT NULL CHECK (amount GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  currency TEXT NOT NULL DEFAULT 'USD',
  name TEXT NOT NULL,
  merchant_name TEXT,
  pending INTEGER NOT NULL DEFAULT 0 CHECK (pending IN (0,1)),
  pending_transaction_id TEXT,
  provider_category TEXT,
  provider_category_detailed TEXT,
  auto_category_key TEXT,
  provenance TEXT NOT NULL,
  removed_at TEXT CHECK (removed_at GLOB '????-??-??T??:??:??.??????Z'),
  user_date TEXT CHECK (date(user_date) IS user_date),
  category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
  notes TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (updated_at GLOB '????-??-??T??:??:??.??????Z'),
  rule_id INTEGER REFERENCES rules(id) ON DELETE SET NULL,
  rule_category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL
) STRICT;
CREATE INDEX transactions_effective_date ON transactions(coalesce(user_date,date) DESC,id DESC) WHERE removed_at IS NULL;
CREATE INDEX transactions_account ON transactions(account_id);
CREATE UNIQUE INDEX transactions_external ON transactions(source,external_id) WHERE external_id IS NOT NULL;
CREATE INDEX transactions_rule_idx ON transactions(rule_id) WHERE rule_id IS NOT NULL;

-- Parts of a transaction. They have its sign and add up to its amount. A null date is the transaction's own.
CREATE TABLE transaction_splits (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  transaction_id TEXT NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
  amount TEXT NOT NULL CHECK (amount GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
  notes TEXT NOT NULL DEFAULT '',
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (updated_at GLOB '????-??-??T??:??:??.??????Z'),
  date TEXT CHECK (date(date) IS date)
) STRICT;
CREATE INDEX transaction_splits_transaction ON transaction_splits(transaction_id);

-- Brokerage activity. It counts in Reports only once a row has a category.
CREATE TABLE investment_transactions (
  id TEXT NOT NULL PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  provider_id TEXT NOT NULL,
  security_id TEXT REFERENCES securities(id) ON DELETE SET NULL,
  date TEXT NOT NULL CHECK (date(date) IS date),
  name TEXT NOT NULL,
  type TEXT NOT NULL,
  subtype TEXT,
  amount TEXT NOT NULL CHECK (amount GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  quantity TEXT NOT NULL DEFAULT '0.000000000000' CHECK (quantity GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  price TEXT CHECK (price GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  fees TEXT CHECK (fees GLOB '*[0-9].[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
  currency TEXT NOT NULL DEFAULT 'USD',
  cancel_transaction_id TEXT,
  category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
  notes TEXT NOT NULL DEFAULT '',
  provenance TEXT NOT NULL,
  removed_at TEXT CHECK (removed_at GLOB '????-??-??T??:??:??.??????Z'),
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (created_at GLOB '????-??-??T??:??:??.??????Z'),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now')) CHECK (updated_at GLOB '????-??-??T??:??:??.??????Z'),
  rule_id INTEGER REFERENCES rules(id) ON DELETE SET NULL,
  rule_category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL
) STRICT;
CREATE INDEX investment_transactions_date_idx ON investment_transactions(date DESC,id DESC);
CREATE INDEX investment_transactions_account_idx ON investment_transactions(account_id);

-- The built-in categories, with the ids PostgreSQL gave them.
INSERT INTO category_groups(id,type,name,sort_order) VALUES
(1,'income','Income',10),
  (2,'transfer','Transfers',10),
  (3,'expense','Gifts & Donations',10),
  (4,'expense','Auto & Transport',20),
  (5,'expense','Housing',30),
  (6,'expense','Food & Dining',40),
  (7,'expense','Shopping',50),
  (8,'expense','Bills & Utilities',60),
  (9,'expense','Travel & Lifestyle',70),
  (10,'expense','Health',80),
  (11,'expense','Other',90);
INSERT INTO categories(id,key,name,group_name,emoji,sort_order,group_id) VALUES
(1,'paychecks','Paychecks','Income','💵',10,1),
  (2,'interest','Interest','Income','🪙',11,1),
  (3,'other_income','Other Income','Income','💰',12,1),
  (4,'transfer','Transfer','Transfers','🔁',20,2),
  (5,'credit_card_payment','Credit Card Payment','Transfers','💳',21,2),
  (6,'groceries','Groceries','Food & Dining','🥑',30,6),
  (7,'restaurants','Restaurants & Bars','Food & Dining','🍽️',31,6),
  (8,'shopping','Shopping','Shopping','🛍️',40,7),
  (9,'rent','Rent','Housing','🏠',50,5),
  (10,'home_improvement','Home Improvement','Housing','🔨',51,5),
  (11,'utilities','Utilities','Bills & Utilities','💡',60,8),
  (12,'insurance','Insurance','Bills & Utilities','☂️',61,8),
  (13,'transportation','Transportation','Auto & Transport','🚗',70,4),
  (14,'travel','Travel','Travel & Lifestyle','✈️',80,9),
  (15,'entertainment','Entertainment','Travel & Lifestyle','🎬',81,9),
  (16,'personal_care','Personal Care','Travel & Lifestyle','💇',82,9),
  (17,'medical','Medical','Health','🩺',90,10),
  (18,'government','Taxes & Government','Other','🏛️',100,11),
  (19,'services','Services','Other','🧾',101,11),
  (20,'fees','Fees','Other','🏦',102,11),
  (21,'uncategorized','Uncategorized','Other','❓',110,11),
  (22,'business_income','Business Income','Income','💰',13,1),
  (23,'gifts','Gifts','Gifts & Donations','🎁',11,3),
  (24,'charity','Charity','Gifts & Donations','🎗️',10,3),
  (25,'taxi','Taxi & Ride Shares','Auto & Transport','🚕',76,4),
  (26,'parking_tolls','Parking & Tolls','Auto & Transport','🅿️',75,4),
  (27,'auto_maintenance','Auto Maintenance','Auto & Transport','🔧',74,4),
  (28,'gas_ev','Gas & EV Charging','Auto & Transport','⛽',73,4),
  (29,'public_transit','Public Transit','Auto & Transport','🚌',72,4),
  (30,'auto_payment','Auto Payment','Auto & Transport','🚘',71,4),
  (31,'mortgage','Mortgage','Housing','🏡',49,5),
  (32,'coffee_shops','Coffee Shops','Food & Dining','☕',32,6),
  (33,'phone','Phone','Bills & Utilities','📱',62,8),
  (34,'rsu','RSU','Income','💹',14,1),
  (35,'espp','ESPP','Income','🤑',15,1),
  (36,'401k_contribution','401k contribution','Income','🌲',16,1),
  (37,'hsa','HSA','Income','🏋️',17,1),
  (38,'dividends_gains','Dividends & Capital Gains','Income','📈',18,1);
