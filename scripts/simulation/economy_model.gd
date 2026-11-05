extends RefCounted
## Integer cash and inventory commit before observers receive either change.

signal transaction_completed(result: Dictionary)

const FarmState = preload("res://scripts/simulation/farm_state.gd")
const Clock = preload("res://scripts/simulation/simulation_clock.gd")
const Catalog = preload("res://scripts/simulation/economy_catalog.gd")
const ModuleCatalog = preload("res://scripts/engineering/module_catalog.gd")
const MAX_STOCK: int = 1000000
const LedgerLimits = preload("res://scripts/persistence/ledger_limits.gd")
const COST_CATEGORIES := ["water", "energy", "equipment", "maintenance"]

var farm: FarmState
var clock: Clock
var settings: Dictionary
var _summary_generation: int = -1
var _summary_count: int = 0
var _summary_bytes: int = 0
var _summary: Dictionary = {}
var _progress: Dictionary = {}


func _init(state: FarmState, shared_clock: Clock = null) -> void:
	farm = state
	clock = shared_clock
	settings = Catalog.config()


func buy_seeds(id: String, quantity: Variant = 1) -> Dictionary:
	if farm.trade_in_progress:
		return _fail("busy", "上一笔交易正在完成，请稍后再试。")
	if not settings.crops.has(id):
		return _fail("unknown_item", "没有这种种子。")
	if not quantity is int or quantity < 1 or quantity > int(settings.max_buy_quantity):
		return _fail("invalid_quantity", "购买数量必须是 1～%d 的整数。" % int(settings.max_buy_quantity))
	var cost: int = int(settings.crops[id].seed_price) * int(quantity)
	if farm.cash < cost:
		return _fail("insufficient_cash", "余额不足：需要 %d 币，目前只有 %d 币。" % [cost, farm.cash])
	if int(farm.seed_stock.get(id, 0)) + int(quantity) > MAX_STOCK:
		return _fail("stock_limit", "种子库存已达到上限。")
	var items: Array = [{"id": id, "name": FarmState.SEED_NAMES[id], "quantity": int(quantity), "unit_price": int(settings.crops[id].seed_price)}]
	var capacity := capacity_error("seed_purchase", "购买%s种子 ×%d" % [FarmState.SEED_NAMES[id], quantity], -cost, items)
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.cash -= cost
	farm.seed_stock[id] = int(farm.seed_stock.get(id, 0)) + int(quantity)
	return _commit("seed_purchase", "购买%s种子 ×%d" % [FarmState.SEED_NAMES[id], quantity], -cost, items)


func sell_produce(id: String, quantity: Variant = 1) -> Dictionary:
	if farm.trade_in_progress:
		return _fail("busy", "上一笔交易正在完成，请稍后再试。")
	if not settings.crops.has(id):
		return _fail("unknown_item", "没有这种农产品。")
	if not quantity is int or quantity < 1 or quantity > MAX_STOCK:
		return _fail("invalid_quantity", "出售数量必须是有效的正整数。")
	return _sell({id: int(quantity)})


func buy_modules(amounts: Dictionary) -> Dictionary:
	if farm.trade_in_progress: return _fail("busy", "上一笔交易正在完成。")
	if amounts.is_empty() or amounts.size() > 9: return _fail("invalid_quantity", "请选择工程模块。")
	var cost: int = 0
	var items: Array = []
	for id in amounts:
		if not id is String: return _fail("unknown_item", "模块 ID 无效。")
		var definition := ModuleCatalog.definition(id)
		var quantity: Variant = amounts[id]
		if definition.is_empty() or not definition.available: return _fail("unknown_item", "该模块尚未开放采购。")
		if not quantity is int or quantity < 1 or quantity > 100: return _fail("invalid_quantity", "模块数量必须是 1～100 的整数。")
		if int(farm.parts_stock.get(id, 0)) + int(quantity) > 1000: return _fail("stock_limit", "零件库存已达到上限。")
		cost += int(definition.price) * int(quantity)
		items.append({"id": id, "name": definition.name, "quantity": quantity, "unit_price": int(definition.price)})
	if farm.cash < cost: return _fail("insufficient_cash", "余额不足：需要 %d 币，目前只有 %d 币。" % [cost, farm.cash])
	var capacity := capacity_error("equipment", "采购工程模块", -cost, items)
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.cash -= cost
	for id in amounts: farm.parts_stock[id] = int(farm.parts_stock.get(id, 0)) + int(amounts[id])
	return _commit("equipment", "采购工程模块", -cost, items)


func sell_all() -> Dictionary:
	if farm.trade_in_progress:
		return _fail("busy", "上一笔交易正在完成，请稍后再试。")
	var amounts: Dictionary = {}
	for id in FarmState.SEED_ORDER:
		if int(farm.produce_stock.get(id, 0)) > 0:
			amounts[id] = int(farm.produce_stock[id])
	return _sell(amounts)


func return_module(id: String, quantity: Variant = 1) -> Dictionary:
	if farm.trade_in_progress: return _fail("busy", "上一笔交易正在完成。")
	var item := ModuleCatalog.definition(id)
	if item.is_empty() or not item.available: return _fail("unknown_item", "请选择已开放的库存模块。")
	if not quantity is int or quantity < 1 or quantity > 1000: return _fail("invalid_quantity", "退货数量必须为 1～1000 的整数。")
	if int(farm.parts_stock.get(id, 0)) < quantity: return _fail("insufficient_stock", "只能退备用库存，已装设备或已铺管段需先拆回。")
	var refund: int = int(item.price) * int(quantity)
	var capacity := capacity_error("equipment_return", "退回备用模块", refund, [{"id": id, "name": item.name, "quantity": quantity, "unit_price": int(item.price)}])
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.parts_stock[id] -= int(quantity)
	farm.cash += refund
	return _commit("equipment_return", "退回备用模块", refund, [{"id": id, "name": item.name, "quantity": quantity, "unit_price": int(item.price)}])


func can_recover() -> bool:
	var cheapest: int = 1000000
	for id in FarmState.SEED_ORDER:
		if int(farm.seed_stock[id]) > 0 or int(farm.produce_stock[id]) > 0: return false
		cheapest = mini(cheapest, int(settings.crops[id].seed_price))
	if farm.cash >= cheapest: return false
	for plot in farm.plots:
		if not plot.crop.is_empty(): return false
	return true


func recover() -> Dictionary:
	if farm.trade_in_progress: return _fail("busy", "上一笔交易正在完成。")
	if not can_recover(): return _fail("recovery_unavailable", "仅没有种子、在田作物或收成，且余额不足购买最低价种子时可领取。可先出售收成或退回备用模块。")
	var amount: int = int(FarmState.TutorialCatalog.config().recovery_cash)
	var capacity := capacity_error("recovery", "应急周转：生菜种子 ×1 与补水备用金", amount, [{"id": "lettuce", "name": FarmState.SEED_NAMES.lettuce, "quantity": 1, "unit_price": 0}])
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.seed_stock.lettuce += 1
	farm.cash += amount
	return _commit("recovery", "应急周转：生菜种子 ×1 与补水备用金", amount, [{"id": "lettuce", "name": FarmState.SEED_NAMES.lettuce, "quantity": 1, "unit_price": 0}])


func _sell(amounts: Dictionary) -> Dictionary:
	if amounts.is_empty():
		return _fail("empty_stock", "目前没有可出售的收成。")
	var income: int = 0
	var items: Array = []
	for id in amounts:
		var count: int = amounts[id]
		if count < 1 or count > MAX_STOCK or count > int(farm.produce_stock.get(id, 0)):
			return _fail("insufficient_stock", "%s库存不足，不能重复出售。" % FarmState.SEED_NAMES[id])
		var price := int(settings.crops[id].produce_price)
		income += count * price
		items.append({"id": id, "name": FarmState.SEED_NAMES[id], "quantity": count, "unit_price": price})
	var capacity := capacity_error("produce_sale", "出售农产品", income, items)
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	for id in amounts:
		farm.produce_stock[id] -= int(amounts[id])
	farm.cash += income
	return _commit("produce_sale", "出售农产品", income, items)


func charge_cost(category: String, amount: Variant, description: String) -> Dictionary:
	if farm.trade_in_progress:
		return _fail("busy", "上一笔交易正在完成，请稍后再试。")
	if category not in COST_CATEGORIES or not amount is int or amount < 0 or amount > MAX_STOCK:
		return _fail("invalid_cost", "费用数据无效。")
	if farm.cash < amount:
		return _fail("insufficient_cash", "余额不足：%s需要 %d 币，目前只有 %d 币。" % [description, amount, farm.cash])
	if amount == 0:
		return {"ok": true, "code": "free", "message": description + "无需费用。", "amount": 0}
	var capacity := capacity_error(category, description, -int(amount), [])
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.cash -= int(amount)
	return _commit(category, description, -int(amount), [])


func refill_can() -> Dictionary:
	if farm.trade_in_progress:
		return _fail("busy", "上一笔交易正在完成，请稍后再试。")
	if farm.watering_charges >= FarmState.CAN_CAPACITY:
		return _fail("can_full", "水壶已经装满了。")
	var fee := int(settings.water_refill_cost)
	if farm.cash < fee:
		return _fail("insufficient_cash", "余额不足：补水需要 %d 币，目前只有 %d 币。" % [fee, farm.cash])
	var capacity := capacity_error("water", "水壶补水", -fee, [])
	if not capacity.is_empty(): return _fail("ledger_capacity", capacity)
	farm.trade_in_progress = true
	farm.cash -= fee
	farm.watering_charges = FarmState.CAN_CAPACITY
	return _commit("water", "水壶补水", -fee, [])


func sale_value() -> int:
	var value: int = 0
	for id in FarmState.SEED_ORDER:
		value += int(farm.produce_stock.get(id, 0)) * int(settings.crops[id].produce_price)
	return value


func totals() -> Dictionary:
	_ensure_summary()
	return _summary.duplicate()


func progress_totals() -> Dictionary:
	_ensure_summary()
	return _progress.duplicate()


func _ensure_summary() -> void:
	if _summary_generation != farm.ledger_generation or _summary_count > farm.ledger.size():
		_summary_generation = farm.ledger_generation
		_summary_count = 0
		_summary_bytes = 0
		_summary = {"sales": 0, "refunds": 0, "recovery": 0, "seed_purchase": 0, "water": 0, "energy": 0, "equipment": 0, "maintenance": 0, "expenses": 0, "net": 0}
		_progress = {"harvests": 0, "sales": 0, "purchases": 0}
	for index in range(_summary_count, farm.ledger.size()):
		var entry: Dictionary = farm.ledger[index]
		_summary_bytes += LedgerLimits.encoded_bytes(entry)
		if entry.category == "opening":
			continue
		if int(entry.amount) > 0:
			if entry.category == "produce_sale": _summary.sales += int(entry.amount)
			elif entry.category == "equipment_return": _summary.refunds += int(entry.amount)
			elif entry.category == "recovery": _summary.recovery += int(entry.amount)
		else:
			_summary.expenses -= int(entry.amount)
			if _summary.has(entry.category): _summary[entry.category] -= int(entry.amount)
		if entry.category == "produce_sale":
			_progress.sales += 1
			for item in entry.items: _progress.harvests += int(item.quantity)
		if entry.category == "seed_purchase": _progress.purchases += 1
	_summary_count = farm.ledger.size()
	_summary.net = int(_summary.sales) + int(_summary.refunds) + int(_summary.recovery) - int(_summary.expenses)


func capacity_error(category: String, description: String, amount: int, items: Array) -> String:
	if farm.ledger.size() >= LedgerLimits.MAX_ENTRIES:
		return "账本已达 50,000 条上限，本次未成交。请先保存并自行复制存档保留，再另开新农场。"
	if farm.cash + amount < 0 or farm.cash + amount > LedgerLimits.MAX_CASH: return "交易后余额超出可保存范围，本次未成交。"
	if description.length() > 256: return "交易说明超过保存上限，本次未成交。"
	_ensure_summary()
	var entry := {"id": farm.next_transaction_id, "minute": clock.total_minutes if clock != null else 480, "category": category, "description": description, "amount": amount, "balance": farm.cash + amount, "items": items}
	if _summary_bytes + LedgerLimits.encoded_bytes(entry) > LedgerLimits.MAX_ENCODED_BYTES:
		return "账本存储预算已满，本次未成交，资金和库存不变。请先保存并保留当前档，再另开新农场。"
	return ""


func _commit(category: String, description: String, amount: int, items: Array) -> Dictionary:
	var entry := {"id": farm.next_transaction_id, "minute": clock.total_minutes if clock != null else 480,
		"category": category, "description": description, "amount": amount, "balance": farm.cash, "items": items.duplicate(true)}
	farm.next_transaction_id += 1
	farm.ledger.append(entry)
	var result := {"ok": true, "code": category, "message": "%s：%s%d 币，余额 %d 币。" % [description, "+" if amount > 0 else "", amount, farm.cash],
		"amount": amount, "transaction_id": entry.id, "items": items.duplicate(true)}
	farm.supplies_changed.emit()
	farm.economy_changed.emit()
	transaction_completed.emit(result)
	farm.trade_in_progress = false
	return result


func _fail(code: String, message: String) -> Dictionary:
	var result := {"ok": false, "code": code, "message": message, "amount": 0}
	# A rejected reentrant call must not recursively notify the callback that caused it.
	if not farm.trade_in_progress:
		farm.trade_in_progress = true
		transaction_completed.emit(result)
		farm.trade_in_progress = false
	return result
