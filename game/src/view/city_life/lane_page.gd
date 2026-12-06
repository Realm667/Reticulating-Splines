extends RefCounted

var capacity := 192
var texture: Texture2DArray
var slots: Dictionary[Image,int] = {}
var images: Array[Image] = []
var pending: Dictionary[int,Image] = {}
var users: Dictionary[Image,int] = {}
var unused: Dictionary[Image,bool] = {}
var requested: Dictionary[Image,bool] = {}
var uploads := 0
var uploaded_bytes := 0

func change(previous: Variant, current: Variant) -> void:
	if previous != null:
		for part: Dictionary in previous.pieces:
			var image: Image = part.image
			var remaining := users[image] - 1
			if remaining > 0:
				users[image] = remaining
			else:
				users.erase(image)
				requested.erase(image)
				if slots.has(image):
					unused[image] = true
	if current != null:
		for part: Dictionary in current.pieces:
			var image: Image = part.image
			users[image] = users.get(image, 0) + 1
			unused.erase(image)
			if not slots.has(image):
				requested[image] = true

func assign() -> void:
	for image in requested:
		var slot := images.size()
		if slot < capacity:
			images.append(image)
		else:
			var victim: Image
			for available in unused:
				victim = available
				break
			assert(victim != null)
			slot = slots[victim]
			unused.erase(victim)
			slots.erase(victim)
			images[slot] = image
		slots[image] = slot
		pending[slot] = image
	requested.clear()

func publish() -> void:
	if pending.is_empty():
		return
	if texture == null:
		var first := images[0]
		var blank := Image.create(first.get_width(),first.get_height(),false,first.get_format())
		var allocation: Array[Image] = []
		allocation.resize(capacity)
		allocation.fill(blank)
		for slot in pending:
			allocation[slot] = pending[slot]
		texture = Texture2DArray.new()
		var status := texture.create_from_images(allocation)
		assert(status==OK)
		uploads += capacity
		uploaded_bytes += capacity * first.get_data_size()
	else:
		for slot in pending:
			texture.update_layer(pending[slot],slot)
			uploads += 1
			uploaded_bytes += pending[slot].get_data_size()
	pending.clear()
