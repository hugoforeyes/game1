extends Node
## Headless QA: the Settings panel's new SFX VOLUME row exists, binds to
## SettingsManager, and drives the SFX audio bus.
## Run: godot --headless --path GameV1 res://tools/SettingsPanelSfxQATest.tscn

func _ready() -> void:
	var failures: Array[String] = []
	var packed: PackedScene = load("res://scenes/ui/SettingsPanel.tscn")
	var panel: Control = packed.instantiate()
	add_child(panel)
	await get_tree().process_frame
	panel.open_panel()
	await get_tree().process_frame

	var sfx_slider: HSlider = panel.get_node_or_null("PanelRoot/PanelVisual/SfxRow/Slider")
	var sfx_value: Label = panel.get_node_or_null("PanelRoot/PanelVisual/SfxRow/Value")
	var sfx_label: Label = panel.get_node_or_null("PanelRoot/PanelVisual/SfxRow/Label")
	if sfx_slider == null or sfx_value == null or sfx_label == null:
		failures.append("SfxRow nodes missing")
	else:
		print("row label='%s' slider=%d value_label='%s'" % [sfx_label.text, int(sfx_slider.value), sfx_value.text])
		var original := SettingsManager.sfx_volume_percent
		sfx_slider.value = 40.0
		sfx_slider.value_changed.emit(40.0)
		await get_tree().process_frame
		if SettingsManager.sfx_volume_percent != 40:
			failures.append("slider did not update SettingsManager (got %d)" % SettingsManager.sfx_volume_percent)
		if sfx_value.text != "40%":
			failures.append("value label did not update (got %s)" % sfx_value.text)
		var bus := AudioServer.get_bus_index("SFX")
		if bus < 0:
			failures.append("SFX bus missing")
		else:
			var expected := linear_to_db(0.4)
			var actual := AudioServer.get_bus_volume_db(bus)
			if absf(actual - expected) > 0.01:
				failures.append("bus volume %.2f != expected %.2f" % [actual, expected])
		SettingsManager.set_sfx_volume_percent(original)

	# AudioManager runtime sanity: a playthrough of one catalog sound must claim
	# a pool player without erroring.
	AudioManager.play("ui_confirm")
	await get_tree().process_frame

	if failures.is_empty():
		print("SETTINGS SFX QA: PASS")
		get_tree().quit(0)
	else:
		for failure in failures:
			print("FAIL: " + failure)
		print("SETTINGS SFX QA: FAIL")
		get_tree().quit(1)
