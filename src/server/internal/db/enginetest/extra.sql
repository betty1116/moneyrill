-- Made-up rows for what the demo data lacks. The same text runs on both engines.
INSERT INTO connections(id,institution,token,products,environment,created_at,last_synced,consent_expires_at) VALUES('c1','Test Bank','x','["transactions","investments"]','sandbox','2026-01-02T03:04:05.123456Z','2026-02-02T03:04:05.000000Z',NULL);
INSERT INTO accounts(id,connection_id,provider_id,name,institution,kind,currency,included,source,last_synced,provider_as_of,holdings_as_of) VALUES
	 ('x-ira','c1','p1','Zoo Ünal IRA','Test Bank','investment','USD',true,'plaid_sandbox','2026-02-02T03:04:05.000000Z','2026-02-01T00:00:00.000000Z','2026-02-01'),
	 ('x-eur',NULL,NULL,'Euro cash','Elsewhere','cash','EUR',true,'manual',NULL,NULL,NULL),
	 ('x-out',NULL,NULL,'Left out','Elsewhere','cash','USD',false,'manual',NULL,NULL,NULL),
	 ('x-none',NULL,NULL,'No balance yet','Elsewhere','loan','USD',true,'manual',NULL,NULL,NULL);
INSERT INTO balance_snapshots(account_id,date,current_balance,provenance,observed_at) VALUES
	 ('x-ira','2025-08-01','0.10000000','imported','2025-08-01T00:00:00.000000Z'),('x-ira','2026-01-05','12345678.12345678','plaid_sandbox','2026-01-05T00:00:00.000000Z'),
	 ('x-ira','2026-01-06',NULL,'plaid_sandbox','2026-01-06T00:00:00.000000Z'),('x-eur','2026-01-05','100.20000000','manual','2026-01-05T00:00:00.000000Z'),
	 ('x-out','2026-01-07','999.00000000','manual','2026-01-07T00:00:00.000000Z'),('x-none','2025-12-01','-0.30000000','manual','2025-12-01T00:00:00.000000Z');
INSERT INTO manual_holdings(account_id,symbol,name,asset_class,quantity,price) VALUES('x-ira','VTI','Total market','US equities','1.12345678','286.42000001'),('x-eur','','Gold','Other','3.00000000','0.00000000'),('demo-ira','BND','Hidden: the provider has holdings','Bonds','1.00000000','1.00000000');
INSERT INTO security_prices(symbol,date,close) VALUES('VTI','2026-01-05','286.42000000'),('BND','2026-01-05','73.14159265');
INSERT INTO sync_runs(started_at,finished_at,status,message) VALUES('2026-01-05T01:02:03.999999Z','2026-01-05T01:02:04.000000Z','ok',''),('2026-01-06T01:02:03.000000Z',NULL,'error','It''s "down"');
INSERT INTO imported_net_worth(date,assets,liabilities,net_worth,source) VALUES('2024-01-01','10.50000000','0.25000000','10.25000000','test'),('2025-08-02','900.00000000','100.00000000','800.00000000','test'),('2026-01-06','1.00000000','1.00000000','0.00000000','test');
UPDATE accounts SET last_synced='2026-01-05T00:00:00.000000Z' WHERE source='simulated';

-- Rules, and transactions with every kind of category, date, sign and name.
INSERT INTO rules(id,sort_order,conditions,category_id,last_applied_at,last_applied_count,created_at,updated_at) VALUES
 (901,2,'{"merchant":{"op":"contains","value":"café"}}',(SELECT id FROM categories WHERE key='restaurants'),'2026-01-03T04:05:06.700000Z',3,'2026-01-01T00:00:00.000000Z','2026-01-01T00:00:00.000000Z'),
 (902,1,'{"amount":{"min":"10"}}',(SELECT id FROM categories WHERE key='travel'),NULL,NULL,'2026-01-01T00:00:00.000000Z','2026-01-01T00:00:00.000000Z');
INSERT INTO categories(id,name,group_name,emoji,sort_order,group_id,created_at) VALUES
 (901,'Éclairs','Food & Dining','',32,(SELECT id FROM category_groups WHERE name='Food & Dining'),'2026-01-01T00:00:00.000000Z'),
 (902,'eggs','Food & Dining','',32,(SELECT id FROM category_groups WHERE name='Food & Dining'),'2026-01-01T00:00:00.000000Z');
INSERT INTO transactions(id,account_id,source,external_id,date,authorized_date,amount,currency,name,merchant_name,pending,auto_category_key,provenance,removed_at,user_date,category_id,notes,rule_id,rule_category_id) VALUES
 ('x:accent','demo-checking','plaid',NULL,'2026-01-05','2026-01-04','12.34567891','USD','CAFÉ ÜNAL 12','Café Ünal',false,'restaurants','test',NULL,NULL,NULL,'Größe 50% off_now \ "quoted"',NULL,NULL),
 ('x:accent2','demo-card','plaid',NULL,'2026-01-05',NULL,'0.00000001','USD','café ünal','CAFÉ ÜNAL',false,'uncategorized','test',NULL,NULL,NULL,'',901,(SELECT id FROM categories WHERE key='restaurants')),
 ('x:Moved','demo-checking','plaid',NULL,'2025-12-31',NULL,'100.10000000','USD','Moved by you','',false,'shopping','test',NULL,'2026-01-02',901,'moved',NULL,NULL),
 ('x:in','demo-checking','plaid',NULL,'2026-01-05',NULL,'-5.55500000','USD','Unknown money in',NULL,false,'uncategorized','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:out','demo-checking','plaid',NULL,'2026-01-05',NULL,'5.55500000','USD','Unknown money out',NULL,false,NULL,'test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:zero','demo-checking','manual',NULL,'2026-01-05',NULL,'0.00000000','USD','Nothing',NULL,false,'nosuchkey','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:eur','x-eur','plaid',NULL,'2026-01-05',NULL,'70.00000000','EUR','Euro lunch','Bistro',false,'restaurants','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:pending','demo-card','plaid',NULL,'2026-01-06',NULL,'70.00000000','USD','Still pending','Bistro',true,'restaurants','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:removed','demo-card','plaid',NULL,'2026-01-06',NULL,'70.00000000','USD','Taken back','Bistro',false,'restaurants','test','2026-01-07T00:00:00.000000Z',NULL,902,'my note',NULL,NULL),
 ('x:left-out','x-out','import','ext-1','2026-01-06',NULL,'33.33000000','USD','From the account left out','Shop_1',false,'shopping','test',NULL,NULL,902,'',NULL,NULL),
 ('x:invest','demo-ira','plaid',NULL,'2024-02-29',NULL,'-250.00000000','USD','Contribution','Employer',false,'paychecks','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:split','demo-card','plaid',NULL,'2025-12-30',NULL,'60.00000000','USD','Big shop','Shopé',false,'shopping','test',NULL,NULL,NULL,'',NULL,NULL),
 ('x:unbalanced','demo-card','plaid',NULL,'2026-01-04',NULL,'-60.00000000','USD','Refund in parts','Shopé',false,'shopping','test',NULL,NULL,NULL,'',NULL,NULL);
INSERT INTO transaction_splits(transaction_id,amount,category_id,notes,sort_order,date) VALUES
 ('x:split','20.10000000',901,'crème',1,NULL),('x:split','19.90000000',NULL,'no category',0,'2026-01-02'),('x:split','20.00000000',(SELECT id FROM categories WHERE key='transfer'),'',2,NULL),
 ('x:unbalanced','-10.00000001',NULL,'',0,NULL),('x:unbalanced','-40.00000000',902,'',0,'2025-11-30');
UPDATE investment_transactions SET category_id=(SELECT id FROM categories WHERE key='dividends_gains'),notes='Dividende für März' WHERE subtype='dividend' AND account_id='demo-broker';
UPDATE investment_transactions SET rule_id=902,rule_category_id=(SELECT id FROM categories WHERE key='uncategorized') WHERE type='fee' OR subtype='deposit';
