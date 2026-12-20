return function(scope)
-- Role and ability links are local rules. Optional item ties from the Battlepass.ru
-- Insanity branches and a difficulty 5 DC Build Brain snapshot (16 Dec 2026).
scope.B.relic_builds={
	-- arc_warden
	flux_repulsor={"magic","arc_warden_flux"},
	double_bubble={"speed","arc_warden_magnetic","item_greater_crit","item_hydras_breath","item_mjollnir"},
	blastfire_wraith={"speed","arc_warden_spark","item_greater_crit","item_hydras_breath","item_mjollnir"},
	attunement_core={"hit","arc_warden_tempest"},
	-- axe
	raging_rotor={"mana","axe_counter","item_octarine_core","item_ultimate_scepter"},
	red_mist_war_drum={"tank","axe_berserkers"},
	executioners_whetstone={"cooldown","axe_culling","item_ristuls_devotion","item_ultimate_scepter"},
	bloody_stew={"heal","axe_battle"},
	-- bex
	bloated_bilesac={"summon","bex_cosmic","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	fertile_wraps={"summon","bex_eldritch"},
	curse_whistle={"heal","bex_shriek","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	engorgers_orb={"tank","bex_howling"},
	-- crystal_maiden
	frosty_locket={"magic","crystal_maiden_crystal","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	miniature_igloo={"cooldown","crystal_maiden_frostbite","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	chilling_cane={"mana","crystal_maiden_brilliance"},
	arctic_coat={"cooldown","crystal_maiden_freezing","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	-- dark_seer
	damathryx_belt={"heal","dark_seer_surge"},
	quantum_knuckles={"hit","dark_seer_vacuum"},
	ishkafels_kaleidoscope={"magic","dark_seer_ion","item_octarine_core","item_ristuls_devotion","item_ultimate_scepter"},
	pocket_mirror={"summon","dark_seer_wall","item_octarine_core","item_ristuls_devotion","item_ultimate_scepter","item_wind_waker"},
	-- dawnbreaker
	gleaming_hammer={"magic","dawnbreaker_celestial"},
	sunward_armor={"tank","dawnbreaker_fire","item_greater_crit","item_ristuls_devotion","item_watchers_gaze"},
	pulsar_explosion={"cooldown","dawnbreaker_solar","item_greater_crit","item_ristuls_devotion","item_ultimate_scepter"},
	solar_battery={"hit","dawnbreaker_luminosity","item_echo_sabre","item_greater_crit","item_satanic"},
	-- dazzle
	dezun_charm={"heal","dazzle_shadow","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	gravediggers_cloak={"cooldown","dazzle_shallow"},
	hexbloom_orchid={"speed","dazzle_poison","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	nothl_sigil={"speed","dazzle_nothl","item_ultimate_scepter"},
	-- gyrocopter
	rocket_rig={"magic","gyrocopter_rocket","item_ultimate_scepter","item_dc_spell_prism","item_octarine_core"},
	aviators_radio={"cooldown","gyrocopter_homing","item_greater_crit","item_hydras_breath","item_ultimate_scepter"},
	napalm_array={"hit","gyrocopter_flak","item_greater_crit","item_hydras_breath","item_ultimate_scepter"},
	wingmans_badge={"summon","gyrocopter_call","item_dc_spell_prism","item_greater_crit","item_octarine_core"},
	-- hoodwink
	seed_repeater={"speed","hoodwink_acorn","item_greater_crit","item_hydras_breath","item_mjollnir"},
	bandits_net={"cooldown","hoodwink_bush","item_greater_crit","item_hydras_breath","item_mjollnir"},
	conifer_caltrops={"run","hoodwink_scurry","item_greater_crit","item_hydras_breath","item_mjollnir"},
	squirrel_scope={"magic","hoodwink_sharpshooter","item_greater_crit","item_hydras_breath","item_mjollnir"},
	-- invoker
	frostbound_compass={"magic","invoker_cold"},
	resounding_gong={"cooldown","invoker_deafening"},
	emberfall_gauntlets={"hit","invoker_alacrity"},
	meteoric_lodestone={"magic","invoker_chaos"},
	solar_mirror={"magic","invoker_sun"},
	-- keeper_of_the_light
	celestial_saddle={"magic","keeper_of_the_light_illuminate"},
	sanctified_shroud={"heal","keeper_of_the_light_blinding"},
	prayer_beads={"cooldown","keeper_of_the_light_chakra"},
	wizards_staff={"mana","keeper_of_the_light_spirit","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	-- kez
	adepts_talon={"tank","kez_shodo"},
	kraws_old_faithful={"hit","kez_raptor"},
	resonant_uchigatana={"hit","kez_echo","item_greater_crit","item_satanic","item_dc_trident"},
	shadowhawks_charm={"speed","kez_ravens"},
	-- kunkka
	sea_legs={"run","kunkka_x"},
	captains_wheel={"cooldown","kunkka_ghostship","item_dc_spell_prism","item_octarine_core","item_ristuls_devotion","item_ultimate_scepter"},
	claddish_cutlass={"hit","kunkka_tidebringer","item_greater_crit","item_ristuls_devotion","item_ultimate_scepter"},
	tiny_boat={"magic","kunkka_torrent"},
	-- largo
	bottomless_gullet={"tank","largo_catchy","item_octarine_core"},
	frogling_flippers={"tank","largo_frogstomp","item_heart","item_kaya_and_sange"},
	swan_song_score={"magic","largo_croak"},
	stomping_metronome={"mana","largo_amphibian"},
	-- legion_commander
	pyrebrand={"tank","legion_commander_press","item_heart","item_ristuls_devotion","item_ultimate_scepter"},
	bronze_legion_emblem={"cooldown","legion_commander_overwhelming","item_greater_crit","item_ristuls_devotion","item_satanic"},
	stonehall_gauntlet={"speed","legion_commander_moment","item_greater_crit","item_ristuls_devotion","item_satanic"},
	commanders_warhorn={"hit","legion_commander_gladiators","item_greater_crit","item_ristuls_devotion","item_satanic"},
	-- lina
	dancing_dragon={"magic","lina_dragon"},
	brightest_core={"hit","lina_light","item_hydras_breath","item_greater_crit"},
	smoldering_soul={"hit","lina_fiery","item_greater_crit","item_hydras_breath","item_satanic"},
	splintered_bolt={"magic","lina_laguna","item_octarine_core","item_ultimate_scepter","item_yasha_and_kaya"},
	-- marci
	porters_gauntlets={"tank","marci_grapple"},
	springstep_boots={"hit","marci_companion"},
	royal_escort_sash={"heal","marci_bodyguard","item_greater_crit","item_satanic","item_ultimate_scepter"},
	tempest_wraps={"speed","marci_unleash","item_greater_crit","item_satanic","item_ultimate_scepter"},
	-- mars
	boomstick={"magic","mars_spear","item_dc_spell_prism","item_ristuls_devotion","item_ultimate_scepter"},
	total_rebuke={"hit","mars_gods","item_dc_spell_prism","item_ristuls_devotion","item_ultimate_scepter"},
	legion_standard={"tank","mars_bulwark","item_dc_spell_prism","item_ristuls_devotion","item_ultimate_scepter"},
	colosseum={"cooldown","mars_arena","item_dc_spell_prism","item_ristuls_devotion","item_ultimate_scepter"},
	-- mirana
	starcallers_sight={"magic","mirana_starfall","item_octarine_core","item_black_king_bar"},
	moonlit_fletching={"cooldown","mirana_arrow"},
	moonstrider_saddle={"run","mirana_leap"},
	sunburst_quiver={"speed","mirana_solar","item_greater_crit","item_hydras_breath","item_mjollnir"},
	-- muerta
	revenant_charm={"magic","muerta_the","item_greater_crit","item_hydras_breath","item_mjollnir"},
	deadeye_flintlocks={"hit","muerta_gunslinger","item_greater_crit","item_hydras_breath","item_mjollnir"},
	restless_round={"cooldown","muerta_dead"},
	veilwalkers_shroud={"speed","muerta_pierce","item_greater_crit","item_hydras_breath","item_mjollnir"},
	-- oracle
	wheel_of_fortune={"magic","oracle_fortunes"},
	fatespinners_threads={"heal","oracle_fates"},
	pyromancers_flint={"cooldown","oracle_purifying"},
	false_prophets_manuscripts={"heal","oracle_false","item_dc_spell_prism","item_octarine_core","item_wind_waker"},
	-- shredder
	warped_saw={"mana","shredder_chakram","item_kaya_and_sange","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	barbed_plate={"tank","shredder_reactive","item_kaya_and_sange","item_ultimate_scepter"},
	whirlwind_rig={"magic","shredder_whirling"},
	lifeline_chain={"tank","shredder_timber","item_kaya_and_sange","item_octarine_core","item_ultimate_scepter"},
	-- snapfire
	spread_shooter={"hit","snapfire_lil","item_dc_ballista","item_greater_crit","item_satanic"},
	sugarsnaps={"heal","snapfire_firesnap"},
	autocannon={"magic","snapfire_mortimer","item_octarine_core","item_dc_spell_prism"},
	dragon_shells={"magic","snapfire_scatterblast","item_octarine_core","item_kaya_and_sange"},
	-- sniper
	drum_magazine={"speed","sniper_take","item_greater_crit","item_hydras_breath","item_satanic"},
	sawed_off_barrel={"hit","sniper_headshot"},
	training_scope={"cooldown","sniper_assassinate","item_greater_crit","item_hydras_breath","item_satanic"},
	flak_bombs={"magic","sniper_shrapnel","item_mjollnir","item_greater_crit"},
	-- spirit_breaker
	frenzied_whistle={"run","spirit_breaker_charge","item_octarine_core","item_dc_trident","item_ultimate_scepter"},
	imperators_regalia={"run","spirit_breaker_bulldoze","item_octarine_core","item_dc_trident","item_ultimate_scepter"},
	heavy_dice={"speed","spirit_breaker_greater","item_octarine_core","item_dc_trident","item_ultimate_scepter"},
	planeshifting_gauntlets={"cooldown","spirit_breaker_nether"},
	-- techies
	medic_spring={"heal","techies_suicide"},
	spare_coil={"tank","techies_reactive"},
	cluster_charge={"magic","techies_sticky"},
	bombastic_ordnance={"mana","techies_land","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	-- troll_warlord
	trick_hatchets={"hit","troll_warlord_berserkers"},
	berserkers_kit={"cooldown","troll_warlord_whirling","item_dc_spell_prism","item_ristuls_devotion","item_ultimate_scepter"},
	rage_band={"speed","troll_warlord_fervor","item_greater_crit","item_satanic","item_watchers_gaze"},
	hypnotic_salts={"hit","troll_warlord_battle","item_greater_crit","item_satanic","item_watchers_gaze"},
	-- ursa
	rampage_paws={"tank","ursa_enrage","item_greater_crit","item_satanic","item_ultimate_scepter"},
	bear_scouts_sash={"speed","ursa_fury","item_bfury","item_greater_crit","item_satanic","item_ultimate_scepter"},
	dirty_claws={"hit","ursa_earthshock"},
	sharp_shredders={"hit","ursa_overpower"},
	-- venomancer
	miasma_fang={"magic","venomancer_venomous","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	serpent_locket={"speed","venomancer_snakekiss","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	nesting_urn={"summon","venomancer_plague","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	spiteblood_gland={"cooldown","venomancer_noxious","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	-- void_spirit
	dimensional_blade={"hit","void_spirit_astral","item_greater_crit","item_octarine_core","item_dc_trident","item_ultimate_scepter"},
	rift_aid_kit={"heal","void_spirit_dissimilate"},
	reverberating_gloves={"speed","void_spirit_resonant","item_greater_crit","item_dc_trident","item_ultimate_scepter"},
	aether_echoes={"magic","void_spirit_astral","item_dc_spell_prism","item_octarine_core","item_ultimate_scepter"},
	-- windrunner
	sunbreeze_twine={"cooldown","windrunner_shackleshot"},
	behemoths_sinew={"magic","windrunner_powershot","item_greater_crit","item_hydras_breath","item_satanic"},
	bladed_fletchettes={"run","windrunner_windrun","item_greater_crit","item_hydras_breath","item_satanic"},
	scattering_prism={"hit","windrunner_focusfire","item_greater_crit","item_hydras_breath","item_satanic"},
	-- Common souvenirs. Neutral entries do not force a combat build.
	admirals_cutlass={"hit"},
	aggrons_lucky_tibia={"cooldown"},
	arcane_bolt={"magic"},
	berserkers_blood={"speed"},
	blade_dance={"hit"},
	bone_guard={"summon"},
	bristleback={"tank"},
	caustic_finale={"magic"},
	chaotic_sacrifice={"summon"},
	clasureme_cloak={"tank"},
	counter_helix={"tank"},
	curiosity={"mana"},
	dark_rift_scythe={"cooldown"},
	death_ward={"cooldown"},
	deploy_turrets={"cooldown"},
	eldwurms_heart={"tank"},
	fatal_bonds={"magic"},
	fire_remnant={"run"},
	froglings={"cooldown"},
	frostbite_skull={"magic"},
	gatling_core={"speed"},
	goblins_greed={"neutral"},
	gorgons_gem={"mana"},
	gummy_vitamin={"neutral"},
	healing_hammer={"speed"},
	healing_ward={"heal"},
	holy_persuasion={"summon"},
	jaw_of_the_vile={"hit"},
	juxtapose={"speed"},
	kazurai_katana={"hit"},
	kraken_shell={"tank"},
	lightning_hands={"speed"},
	mark={"hit"},
	monkeys_paw={"neutral"},
	moon_glaive={"hit"},
	nishai_totem={"cooldown"},
	old_pebble={"tank"},
	overload={"speed"},
	oyo_malt_draught={"neutral"},
	proximity_mine={"run"},
	purification={"heal"},
	riftshadow_crystal={"neutral"},
	runic_infusion={"neutral"},
	shadow_wave={"heal"},
	shopkeepers_favor={"neutral"},
	shukuchi={"run"},
	side_gunner={"hit"},
	spectral_prowlers={"hit"},
	stormcrafters_armor={"tank"},
	strygwyrs_tooth={"speed"},
	sun_beam={"cooldown"},
	supernova={"tank"},
	tag_team={"speed"},
	tailwind={"speed"},
	tether={"heal"},
	trample_hooves={"run"},
	unicycle={"neutral"},
	veil_of_avernus={"tank"},
	whirling_death={"magic"},
	wild_raptors={"summon"},
	wisp_spirits={"magic"},
}
scope.B.offline_core={
	arc_warden={"item_power_treads","item_mjollnir","item_greater_crit","item_hydras_breath","item_dc_trident","item_satanic"},
	axe={"item_ultimate_scepter","item_ristuls_devotion","item_berserkers_sabatons"},
	bex={"item_ristuls_devotion","item_octarine_core","item_ultimate_scepter","item_wind_waker"},
	crystal_maiden={"item_ultimate_scepter","item_octarine_core","item_dc_boots_of_bearing","item_wind_waker","item_dc_spell_prism"},
	dark_seer={"item_ultimate_scepter","item_ristuls_devotion","item_octarine_core","item_wind_waker"},
	dawnbreaker={"item_ristuls_devotion","item_greater_crit","item_berserkers_sabatons","item_assault"},
	dazzle={"item_guardian_greaves","item_ultimate_scepter","item_octarine_core","item_dc_spell_prism","item_wind_waker"},
	gyrocopter={"item_greater_crit","item_hydras_breath","item_satanic","item_ultimate_scepter"},
	hoodwink={"item_greater_crit","item_hydras_breath","item_mjollnir","item_treads_of_ermacor","item_butterfly","item_watchers_gaze"},
	invoker={"item_ultimate_scepter","item_octarine_core","item_dc_trident"},
	keeper_of_the_light={"item_octarine_core","item_ultimate_scepter","item_dc_boots_of_bearing","item_dc_spell_prism","item_wind_waker"},
	kez={"item_treads_of_ermacor","item_greater_crit","item_satanic","item_dc_trident","item_ultimate_scepter","item_watchers_gaze"},
	kunkka={"item_ultimate_scepter","item_ristuls_devotion","item_octarine_core","item_berserkers_sabatons","item_dc_spell_prism"},
	largo={"item_ristuls_devotion","item_guardian_greaves","item_ultimate_scepter","item_kaya_and_sange","item_wind_waker"},
	legion_commander={"item_ristuls_devotion","item_greater_crit","item_berserkers_sabatons","item_assault"},
	lina={"item_greater_crit","item_octarine_core","item_hydras_breath","item_ultimate_scepter"},
	marci={"item_greater_crit","item_ultimate_scepter","item_berserkers_sabatons","item_satanic"},
	mars={"item_ultimate_scepter","item_ristuls_devotion","item_berserkers_sabatons","item_dc_spell_prism"},
	mirana={"item_greater_crit","item_hydras_breath","item_treads_of_ermacor","item_mjollnir"},
	muerta={"item_power_treads","item_greater_crit","item_hydras_breath","item_mjollnir","item_devastator","item_dc_ballista"},
	oracle={"item_guardian_greaves","item_ultimate_scepter","item_octarine_core","item_wind_waker","item_dc_spell_prism"},
	shredder={"item_kaya_and_sange","item_guardian_greaves","item_ultimate_scepter","item_octarine_core","item_bloodstone","item_wind_waker"},
	snapfire={"item_greater_crit","item_hydras_breath","item_watchers_gaze","item_satanic"},
	sniper={"item_treads_of_ermacor","item_greater_crit","item_hydras_breath","item_mjollnir","item_satanic"},
	spirit_breaker={"item_ultimate_scepter","item_dc_trident","item_octarine_core","item_berserkers_sabatons","item_ristuls_devotion","item_wind_waker"},
	techies={"item_ultimate_scepter","item_octarine_core","item_dc_trident","item_dc_spell_prism","item_wind_waker"},
	troll_warlord={"item_ultimate_scepter","item_greater_crit"},
	ursa={"item_greater_crit","item_satanic","item_ultimate_scepter"},
	venomancer={"item_octarine_core","item_ultimate_scepter","item_dc_boots_of_bearing","item_wind_waker"},
	void_spirit={"item_dc_trident","item_greater_crit","item_ultimate_scepter","item_octarine_core","item_treads_of_ermacor"},
	windrunner={"item_power_treads","item_greater_crit","item_hydras_breath","item_mjollnir","item_satanic"},
}

-- Share of attack on a 0..100 scale, primary equipment, attack/utility
-- alternatives, spell/secondary alternatives and protection under pressure.
-- These are bids for real offers, never an unconditional shopping queue.
local function gear(str)
	local result={}
	for token in str:gmatch("%S+") do result[#result+1]="item_"..token end
	return result
end
local function route(weight,core,attack,spell,defense)
	return {weight=weight/100,core=gear(core),attack=gear(attack),spell=gear(spell),defense="item_"..defense}
end
scope.B.hero_routes={
	arc_warden=route(72,"greater_crit mjollnir","hydras_breath butterfly","octarine_core ultimate_scepter","hurricane_pike"),
	axe=route(32,"ultimate_scepter shivas_guard","assault blade_mail","octarine_core kaya_and_sange","heart"),
	bex=route(14,"ultimate_scepter octarine_core","ristuls_devotion guardian_greaves","bloodstone dc_spell_prism","shivas_guard"),
	crystal_maiden=route(13,"ultimate_scepter octarine_core","guardian_greaves kaya_and_sange","dc_spell_prism bloodstone","black_king_bar"),
	dark_seer=route(22,"ultimate_scepter shivas_guard","assault mjollnir","octarine_core bloodstone","kaya_and_sange"),
	dawnbreaker=route(60,"ultimate_scepter assault","greater_crit echo_sabre","octarine_core shivas_guard","heart"),
	dazzle=route(19,"guardian_greaves octarine_core","mjollnir hurricane_pike","ultimate_scepter dc_spell_prism","shivas_guard"),
	gyrocopter=route(71,"ultimate_scepter greater_crit","hydras_breath mjollnir","octarine_core dc_spell_prism","satanic"),
	hoodwink=route(71,"greater_crit mjollnir","hydras_breath butterfly","octarine_core ultimate_scepter","hurricane_pike"),
	invoker=route(23,"ultimate_scepter octarine_core","mjollnir greater_crit","dc_spell_prism kaya_and_sange","shivas_guard"),
	keeper_of_the_light=route(12,"octarine_core ultimate_scepter","guardian_greaves dc_boots_of_bearing","dc_spell_prism kaya_and_sange","shivas_guard"),
	kez=route(82,"greater_crit ultimate_scepter","satanic butterfly","assault sange_and_yasha","black_king_bar"),
	kunkka=route(57,"ultimate_scepter greater_crit","assault echo_sabre","octarine_core dc_spell_prism","shivas_guard"),
	largo=route(10,"guardian_greaves kaya_and_sange","heart shivas_guard","octarine_core ultimate_scepter","heart"),
	legion_commander=route(77,"assault greater_crit","satanic echo_sabre","ultimate_scepter ristuls_devotion","black_king_bar"),
	lina=route(57,"ultimate_scepter yasha_and_kaya","greater_crit hydras_breath","octarine_core dc_spell_prism","black_king_bar"),
	marci=route(78,"ultimate_scepter greater_crit","satanic basher","assault echo_sabre","black_king_bar"),
	mars=route(55,"ultimate_scepter assault","greater_crit echo_sabre","octarine_core dc_spell_prism","shivas_guard"),
	mirana=route(64,"ultimate_scepter mjollnir","greater_crit hydras_breath","octarine_core dc_spell_prism","hurricane_pike"),
	muerta=route(68,"greater_crit mjollnir","hydras_breath butterfly","octarine_core yasha_and_kaya","black_king_bar"),
	oracle=route(10,"ultimate_scepter octarine_core","guardian_greaves kaya_and_sange","dc_spell_prism bloodstone","shivas_guard"),
	shredder=route(12,"kaya_and_sange ultimate_scepter","shivas_guard guardian_greaves","bloodstone octarine_core","eternal_shroud"),
	snapfire=route(59,"greater_crit ultimate_scepter","hydras_breath mjollnir","octarine_core dc_spell_prism","hurricane_pike"),
	sniper=route(85,"greater_crit hydras_breath","mjollnir butterfly","dc_ballista ultimate_scepter","hurricane_pike"),
	spirit_breaker=route(49,"ultimate_scepter sange_and_yasha","assault berserkers_sabatons","octarine_core dc_spell_prism","shivas_guard"),
	techies=route(12,"ultimate_scepter octarine_core","kaya_and_sange shivas_guard","dc_spell_prism bloodstone","black_king_bar"),
	troll_warlord=route(84,"greater_crit satanic","mjollnir butterfly","ultimate_scepter sange_and_yasha","black_king_bar"),
	ursa=route(84,"greater_crit satanic","assault basher","ultimate_scepter sange_and_yasha","black_king_bar"),
	venomancer=route(19,"octarine_core ultimate_scepter","ristuls_devotion dc_boots_of_bearing","bloodstone dc_spell_prism","shivas_guard"),
	void_spirit=route(43,"ultimate_scepter octarine_core","greater_crit echo_sabre","kaya_and_sange dc_spell_prism","shivas_guard"),
	windrunner=route(72,"mjollnir greater_crit","hydras_breath monkey_king_bar","ultimate_scepter octarine_core","hurricane_pike"),
}

-- Battlepass.ru /dota2/temnyy-karnaval/balagan-bezumiya/geroi, Insanity, 2026-12-20.
-- Relative win rate is in percentage points within this hero. A missing estimate stays nil.
local function path(skill,prefix,n,delta,boot,core,open,relics)
	local function words(txt,p)
		local out={}
		for key in txt:gmatch("%S+") do out[#out+1]=(p or "")..key end
		return out
	end
	return {skill=skill,prefix=prefix,n=n,delta=delta,boot=boot and "item_"..boot,
		items=words(core,"item_"),opening=words(open,"item_"),relics=words(relics)}
end
scope.B.meta_routes={
	arc_warden={
		path("Magnetic Field","arc_warden_magnetic_field",544,0.5,"power_treads","greater_crit satanic hydras_breath mjollnir dc_ballista dc_trident","gloves belt_of_strength power_treads","double_bubble blastfire_wraith attunement_core flux_repulsor"),
		path("Spark Wraith","arc_warden_spark_wraith",480,0.9,"power_treads","greater_crit dc_trident hydras_breath ultimate_scepter mjollnir satanic","gloves belt_of_strength power_treads","blastfire_wraith attunement_core double_bubble flux_repulsor"),
		path("Tempest Double","arc_warden_tempest_double",458,1.4,"power_treads","greater_crit hydras_breath satanic mjollnir dc_trident dc_ballista","gloves belt_of_strength power_treads","attunement_core double_bubble blastfire_wraith gatling_core"),
		path("Flux","arc_warden_flux",332,nil,"power_treads","greater_crit dc_trident hydras_breath satanic mjollnir dc_ballista","gloves belt_of_strength power_treads","flux_repulsor blastfire_wraith attunement_core double_bubble"),
	},
	axe={
		path("Counter Helix","axe_counter_helix",3307,4.6,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_arcanists_armor wind_waker assault dc_vermillion_robe","blades_of_attack chainmail belt_of_strength","raging_rotor red_mist_war_drum berserkers_blood bloody_stew"),
		path("Battle Hunger","axe_battle_hunger",895,-4.9,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_arcanists_armor dc_vermillion_robe wind_waker assault","blades_of_attack chainmail phase_boots","raging_rotor bloody_stew red_mist_war_drum executioners_whetstone"),
		path("Berserker's Call","axe_berserkers_call",793,-6.9,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_arcanists_armor assault dc_vermillion_robe wind_waker","blades_of_attack chainmail phase_boots","red_mist_war_drum raging_rotor executioners_whetstone bristleback"),
		path("Culling Blade","axe_culling_blade",742,-5.6,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_arcanists_armor dc_vermillion_robe assault wind_waker","blades_of_attack chainmail belt_of_strength","executioners_whetstone raging_rotor red_mist_war_drum bloody_stew"),
	},
	bex={
		path("Cosmic Horrors","bex_cosmic_horrors",734,-0.1,"dc_boots_of_bearing","octarine_core ultimate_scepter wind_waker dc_spell_prism ristuls_devotion dc_arcanists_armor","wind_lace void_stone robe","bloated_bilesac fertile_wraps curse_whistle engorgers_orb"),
		path("Shriek of Shuggoth","bex_shriek",634,2.1,"dc_boots_of_bearing","octarine_core wind_waker ultimate_scepter ristuls_devotion dc_spell_prism dc_trident","wind_lace ring_of_basilius void_stone","curse_whistle bloated_bilesac engorgers_orb fertile_wraps"),
		path("Engorge","bex_howling_mass",257,nil,"dc_boots_of_bearing","octarine_core ultimate_scepter ristuls_devotion wind_waker dc_quickening_charm consecrated_wraps","wind_lace void_stone robe","engorgers_orb bloated_bilesac curse_whistle fertile_wraps"),
		path("Eldritch Grasp","bex_eldritch_grasp",237,nil,"dc_boots_of_bearing","octarine_core ultimate_scepter wind_waker ristuls_devotion dc_spell_prism dc_arcanists_armor","wind_lace ring_of_regen dc_tranquil_boots","fertile_wraps bloated_bilesac curse_whistle engorgers_orb"),
	},
	crystal_maiden={
		path("Freezing Field","crystal_maiden_freezing_field",1189,0.3,"dc_boots_of_bearing","ultimate_scepter octarine_core wind_waker dc_spell_prism wand_of_the_brine dc_timeless_relic","wind_lace ring_of_regen dc_tranquil_boots","arctic_coat chilling_cane frosty_locket miniature_igloo"),
		path("Crystal Nova","crystal_maiden_crystal_nova",640,-3.2,"dc_boots_of_bearing","ultimate_scepter octarine_core wind_waker dc_spell_prism cyclone dc_trickster_cloak","wind_lace ring_of_regen dc_tranquil_boots","frosty_locket arctic_coat chilling_cane miniature_igloo"),
		path("Frostbite","crystal_maiden_frostbite",548,3.8,"dc_boots_of_bearing","octarine_core ultimate_scepter wind_waker dc_spell_prism wand_of_the_brine dc_trickster_cloak","wind_lace ring_of_regen dc_tranquil_boots","miniature_igloo frosty_locket chilling_cane arctic_coat"),
		path("Arcane Aura","crystal_maiden_brilliance_aura",344,nil,"dc_boots_of_bearing","octarine_core ultimate_scepter wind_waker dc_spell_prism cyclone wand_of_the_brine","wind_lace ring_of_regen dc_tranquil_boots","arctic_coat miniature_igloo gorgons_gem frosty_locket"),
	},
	dark_seer={
		path("Ion Shell","dark_seer_ion_shell",967,-1.8,"guardian_greaves","ultimate_scepter ristuls_devotion octarine_core wind_waker dc_spell_prism dc_arcanists_armor","wind_lace ring_of_basilius robe","ishkafels_kaleidoscope pocket_mirror quantum_knuckles proximity_mine"),
		path("Wall of Replica","dark_seer_wall_of_replica",547,1.1,"dc_boots_of_bearing","ultimate_scepter ristuls_devotion octarine_core wind_waker dc_arcanists_armor dc_spell_prism","wind_lace robe ring_of_basilius","pocket_mirror quantum_knuckles ishkafels_kaleidoscope aggrons_lucky_tibia"),
		path("Surge","dark_seer_surge",562,1.5,"dc_boots_of_bearing","ristuls_devotion wind_waker ultimate_scepter octarine_core dc_arcanists_armor dc_spell_prism","wind_lace ring_of_basilius robe","pocket_mirror proximity_mine damathryx_belt ishkafels_kaleidoscope"),
		path("Vacuum","dark_seer_vacuum",451,0,"guardian_greaves","ristuls_devotion ultimate_scepter octarine_core wind_waker dc_arcanists_armor dc_spell_prism","ring_of_basilius robe wind_lace","quantum_knuckles pocket_mirror ishkafels_kaleidoscope proximity_mine"),
	},
	dawnbreaker={
		path("Luminosity","dawnbreaker_luminosity",1907,3.6,"berserkers_sabatons","greater_crit echo_sabre satanic ristuls_devotion watchers_gaze assault","blades_of_attack gloves chainmail","solar_battery sunward_armor pulsar_explosion gleaming_hammer"),
		path("Starbreaker","dawnbreaker_fire_wreath",841,-1.5,"berserkers_sabatons","greater_crit echo_sabre ristuls_devotion satanic watchers_gaze assault","blades_of_attack gloves chainmail","sunward_armor solar_battery gleaming_hammer pulsar_explosion"),
		path("Solar Guardian","dawnbreaker_solar_guardian",738,-4.8,"berserkers_sabatons","ristuls_devotion ultimate_scepter greater_crit echo_sabre dc_arcanists_armor assault","blades_of_attack chainmail gloves","pulsar_explosion gleaming_hammer sunward_armor solar_battery"),
		path("Celestial Hammer","dawnbreaker_celestial_hammer",633,-4.1,"berserkers_sabatons","ristuls_devotion greater_crit ultimate_scepter echo_sabre assault satanic","blades_of_attack chainmail gloves","pulsar_explosion gleaming_hammer solar_battery sunward_armor"),
	},
	dazzle={
		path("Shallow Grave","dazzle_shallow_grave",2093,2.6,"guardian_greaves","octarine_core dc_spell_prism ultimate_scepter wind_waker cyclone dc_trickster_cloak","void_stone wizard_hat wind_lace","dezun_charm hexbloom_orchid gravediggers_cloak froglings"),
		path("Shadow Wave","dazzle_shadow_wave",883,-0.9,"guardian_greaves","ultimate_scepter octarine_core dc_spell_prism wind_waker dc_trickster_cloak dc_trident","wizard_hat staff_of_wizardry ring_of_basilius","dezun_charm hexbloom_orchid gravediggers_cloak nothl_sigil"),
		path("Poison Touch","dazzle_poison_touch",377,nil,"guardian_greaves","ultimate_scepter octarine_core dc_spell_prism wind_waker dc_trident greater_crit","belt_of_strength void_stone wind_lace","hexbloom_orchid nothl_sigil dezun_charm gravediggers_cloak"),
		path("Nothl Projection","dazzle_nothl_projection",299,nil,"guardian_greaves","octarine_core ultimate_scepter dc_spell_prism wind_waker dc_trident dc_trickster_cloak","void_stone wizard_hat staff_of_wizardry","dezun_charm nothl_sigil hexbloom_orchid gravediggers_cloak"),
	},
	gyrocopter={
		path("Flak Cannon","gyrocopter_flak_cannon",2124,1,"treads_of_ermacor","greater_crit satanic ultimate_scepter hydras_breath dc_ballista mjollnir","blades_of_attack gloves boots_of_elves","napalm_array wingmans_badge eldwurms_heart moon_glaive"),
		path("Call Down","gyrocopter_call_down",1360,-2.3,"power_treads","octarine_core greater_crit dc_spell_prism ultimate_scepter hydras_breath satanic","gloves blades_of_attack boots_of_elves","wingmans_badge aviators_radio napalm_array rocket_rig"),
		path("Rocket Barrage","gyrocopter_rocket_barrage",1281,0.8,"power_treads","greater_crit octarine_core dc_spell_prism wind_waker hydras_breath ultimate_scepter","gloves blades_of_attack boots_of_elves","rocket_rig wingmans_badge aviators_radio napalm_array"),
		path("Homing Missile","gyrocopter_homing_missile",646,-0.1,"treads_of_ermacor","greater_crit ultimate_scepter satanic hydras_breath dc_ballista octarine_core","gloves blades_of_attack boots_of_elves","aviators_radio napalm_array wingmans_badge rocket_rig"),
	},
	hoodwink={
		path("Acorn Shot","hoodwink_acorn_shot",2672,2.4,"treads_of_ermacor","greater_crit hydras_breath mjollnir watchers_gaze dc_ballista butterfly","gloves boots_of_elves power_treads","seed_repeater conifer_caltrops bandits_net moon_glaive"),
		path("Scurry","hoodwink_scurry",1007,-1,"treads_of_ermacor","greater_crit hydras_breath mjollnir watchers_gaze dc_ballista wind_waker","gloves boots_of_elves power_treads","conifer_caltrops seed_repeater bandits_net squirrel_scope"),
		path("Bushwhack","hoodwink_bushwhack",682,-1.5,"treads_of_ermacor","greater_crit hydras_breath mjollnir watchers_gaze dc_ballista wind_waker","gloves boots_of_elves power_treads","bandits_net seed_repeater conifer_caltrops squirrel_scope"),
		path("Sharpshooter","hoodwink_sharpshooter",548,-6.6,"power_treads","greater_crit hydras_breath mjollnir wind_waker dc_ballista watchers_gaze","gloves boots_of_elves power_treads","squirrel_scope seed_repeater bandits_net conifer_caltrops"),
	},
	invoker={
		path("Alacrity","invoker_alacrity",396,6.5,"treads_of_ermacor","octarine_core wind_waker ultimate_scepter dc_trident dc_spell_prism bloodthorn","robe void_stone gloves","emberfall_gauntlets resounding_gong meteoric_lodestone solar_mirror"),
		path("Chaos Meteor","invoker_chaos_meteor",302,nil,"power_treads","octarine_core ultimate_scepter dc_trident dc_spell_prism wind_waker cyclone","robe void_stone mantle","meteoric_lodestone solar_mirror emberfall_gauntlets resounding_gong"),
		path("Sun Strike","invoker_sun_strike",281,nil,"power_treads","octarine_core ultimate_scepter dc_spell_prism dc_trident wind_waker dc_timeless_relic","robe staff_of_wizardry void_stone","solar_mirror meteoric_lodestone emberfall_gauntlets resounding_gong"),
	},
	keeper_of_the_light={
		path("Chakra Magic","keeper_of_the_light_chakra_magic",758,-0.8,"dc_boots_of_bearing","octarine_core wind_waker dc_spell_prism ultimate_scepter ristuls_devotion dc_trident","wind_lace ring_of_regen dc_tranquil_boots","wizards_staff prayer_beads celestial_saddle deploy_turrets"),
		path("Spirit Form","keeper_of_the_light_spirit_form",460,-2.3,"dc_boots_of_bearing","octarine_core wind_waker ultimate_scepter dc_spell_prism ristuls_devotion dc_trickster_cloak","wind_lace ring_of_regen dc_tranquil_boots","wizards_staff prayer_beads celestial_saddle sanctified_shroud"),
		path("Illuminate","keeper_of_the_light_illuminate",458,3.3,"dc_boots_of_bearing","octarine_core wind_waker ultimate_scepter ristuls_devotion dc_spell_prism dc_trident","wind_lace ring_of_regen dc_tranquil_boots","celestial_saddle wizards_staff prayer_beads sanctified_shroud"),
		path("Blinding Light","keeper_of_the_light_blinding_light",240,nil,"dc_boots_of_bearing","octarine_core wind_waker ultimate_scepter ristuls_devotion dc_spell_prism dc_trickster_cloak","wind_lace ring_of_regen dc_tranquil_boots","sanctified_shroud wizards_staff prayer_beads celestial_saddle"),
	},
	kez={
		path("Falcon Rush","kez_falcon_rush",1847,3.5,"treads_of_ermacor","greater_crit satanic dc_trident watchers_gaze echo_sabre ultimate_scepter","blades_of_attack gloves boots_of_elves","resonant_uchigatana blade_dance tag_team juxtapose"),
		path("Shodo Sai","kez_shodo_sai",1082,-0.8,"treads_of_ermacor","greater_crit satanic dc_trident echo_sabre watchers_gaze ultimate_scepter","blades_of_attack gloves boots_of_elves","resonant_uchigatana blade_dance kraws_old_faithful tag_team"),
		path("Kazurai Katana","kez_kazurai_katana",685,7.5,"treads_of_ermacor","greater_crit satanic echo_sabre dc_trident watchers_gaze dc_apex","blades_of_attack gloves boots_of_elves","kraws_old_faithful blade_dance juxtapose tag_team"),
		path("Talon Toss","kez_talon_toss",571,-6,"treads_of_ermacor","greater_crit satanic dc_trident echo_sabre watchers_gaze ultimate_scepter","blades_of_attack gloves boots_of_elves","kraws_old_faithful tag_team blade_dance resonant_uchigatana"),
	},
	kunkka={
		path("Ghostship","kunkka_ghostship",2787,4.7,"berserkers_sabatons","ultimate_scepter octarine_core dc_spell_prism ristuls_devotion wind_waker cyclone","blades_of_attack chainmail phase_boots","captains_wheel tiny_boat claddish_cutlass sea_legs"),
		path("Tidebringer","kunkka_tidebringer",2445,-1,"berserkers_sabatons","greater_crit echo_sabre ristuls_devotion satanic ultimate_scepter octarine_core","blades_of_attack chainmail phase_boots","claddish_cutlass captains_wheel tiny_boat tag_team"),
		path("Torrent","kunkka_torrent",1750,-5.4,"berserkers_sabatons","ultimate_scepter octarine_core ristuls_devotion dc_spell_prism wind_waker greater_crit","blades_of_attack chainmail phase_boots","captains_wheel tiny_boat sea_legs claddish_cutlass"),
	},
	largo={
		path("Croak of Genius","largo_croak_of_genius",292,nil,"guardian_greaves","ultimate_scepter ristuls_devotion kaya_and_sange wind_waker dc_arcanists_armor dc_trickster_cloak","ring_of_basilius wizard_hat arcane_boots","stomping_metronome swan_song_score frogling_flippers bottomless_gullet"),
		path("Frogstomp","largo_frogstomp",324,nil,"guardian_greaves","ultimate_scepter ristuls_devotion kaya_and_sange dc_arcanists_armor wind_waker octarine_core","ring_of_basilius wizard_hat wind_lace","stomping_metronome frogling_flippers swan_song_score bottomless_gullet"),
		path("Island Elixir","largo_healing_song",253,nil,"guardian_greaves","ultimate_scepter ristuls_devotion kaya_and_sange wind_waker dc_arcanists_armor octarine_core","ring_of_basilius wizard_hat wind_lace","stomping_metronome frogling_flippers purification swan_song_score"),
		path("Bullbelly Blitz","largo_fight_song",250,nil,"guardian_greaves","ultimate_scepter ristuls_devotion kaya_and_sange wind_waker dc_arcanists_armor bloodstone","ring_of_basilius wind_lace wizard_hat","stomping_metronome frogling_flippers swan_song_score bottomless_gullet"),
	},
	legion_commander={
		path("Gladiators, Unite!","legion_commander_gladiators_unite",14515,3.9,"berserkers_sabatons","greater_crit ristuls_devotion echo_sabre satanic assault dc_spell_prism","blades_of_attack chainmail gloves","commanders_warhorn stonehall_gauntlet bronze_legion_emblem pyrebrand"),
		path("Moment of Courage","legion_commander_moment_of_courage",7012,-1.8,"berserkers_sabatons","greater_crit echo_sabre satanic ristuls_devotion assault watchers_gaze","blades_of_attack chainmail gloves","stonehall_gauntlet commanders_warhorn bronze_legion_emblem tag_team"),
		path("Overwhelming Odds","legion_commander_overwhelming_odds",2509,-10.3,"berserkers_sabatons","greater_crit ristuls_devotion satanic assault echo_sabre watchers_gaze","blades_of_attack chainmail gloves","bronze_legion_emblem stonehall_gauntlet commanders_warhorn pyrebrand"),
		path("Press The Attack","legion_commander_press_the_attack",1160,-8,"berserkers_sabatons","ultimate_scepter greater_crit ristuls_devotion assault satanic echo_sabre","blades_of_attack chainmail phase_boots","pyrebrand stonehall_gauntlet commanders_warhorn bronze_legion_emblem"),
	},
	lina={
		path("Fiery Soul","lina_fiery_soul",2469,5.2,"power_treads","greater_crit hydras_breath satanic dc_ballista mjollnir wind_waker","gloves robe blades_of_attack","smoldering_soul brightest_core dancing_dragon lightning_hands"),
		path("Laguna Blade","lina_laguna_blade",1895,-2.2,"power_treads","octarine_core ultimate_scepter wind_waker yasha_and_kaya dc_spell_prism greater_crit","robe void_stone gloves","splintered_bolt dancing_dragon brightest_core smoldering_soul"),
		path("Dragon Slave","lina_dragon_slave",1481,-4.4,"power_treads","octarine_core ultimate_scepter greater_crit yasha_and_kaya wind_waker hydras_breath","robe gloves void_stone","dancing_dragon brightest_core smoldering_soul splintered_bolt"),
		path("Light Strike Array","lina_light_strike_array",1322,-1.7,"power_treads","octarine_core ultimate_scepter greater_crit wind_waker yasha_and_kaya dc_spell_prism","robe gloves void_stone","dancing_dragon brightest_core smoldering_soul splintered_bolt"),
	},
	marci={
		path("Unleash","marci_unleash",3023,0.4,"berserkers_sabatons","greater_crit ultimate_scepter satanic echo_sabre sange_and_yasha ristuls_devotion","blades_of_attack gloves chainmail","tempest_wraps royal_escort_sash springstep_boots tag_team"),
		path("Bodyguard","marci_bodyguard",1522,-0.6,"berserkers_sabatons","greater_crit ultimate_scepter satanic echo_sabre ristuls_devotion dc_apex","blades_of_attack gloves chainmail","royal_escort_sash tempest_wraps springstep_boots tag_team"),
		path("Bodyguard и Unleash","marci_bodyguard",760,4.6,"berserkers_sabatons","greater_crit ultimate_scepter satanic ristuls_devotion echo_sabre dc_apex","blades_of_attack chainmail gloves","tempest_wraps royal_escort_sash springstep_boots tag_team"),
	},
	mars={
		path("Arena Of Blood","mars_arena_of_blood",5450,3.3,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_spell_prism dc_arcanists_armor octarine_core wind_waker","blades_of_attack chainmail ring_of_health","colosseum legion_standard boomstick total_rebuke"),
		path("Spear of Mars","mars_spear",1104,-4.5,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_spell_prism dc_arcanists_armor wind_waker octarine_core","blades_of_attack chainmail gloves","boomstick colosseum legion_standard total_rebuke"),
		path("Bulwark","mars_bulwark",958,-3.6,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_spell_prism dc_arcanists_armor wind_waker octarine_core","blades_of_attack chainmail gloves","legion_standard colosseum boomstick total_rebuke"),
		path("God's Rebuke","mars_gods_rebuke",1475,-6,"berserkers_sabatons","ultimate_scepter ristuls_devotion dc_spell_prism dc_arcanists_armor wind_waker assault","blades_of_attack chainmail phase_boots","total_rebuke colosseum legion_standard boomstick"),
	},
	mirana={
		path("Solar Flare","mirana_solar_flare",1348,2.6,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista mjollnir octarine_core","gloves boots_of_elves blades_of_attack","sunburst_quiver moonstrider_saddle starcallers_sight moonlit_fletching"),
		path("Starstorm","mirana_starfall",515,-4.5,"treads_of_ermacor","greater_crit ultimate_scepter dc_trident hydras_breath octarine_core satanic","gloves boots_of_elves power_treads","starcallers_sight sunburst_quiver moonstrider_saddle moonlit_fletching"),
		path("Leap","mirana_leap",450,1.4,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista mjollnir dc_trident","gloves boots_of_elves blades_of_attack","moonstrider_saddle sunburst_quiver gatling_core eldwurms_heart"),
		path("Sacred Arrow","mirana_arrow",374,nil,"treads_of_ermacor","greater_crit ultimate_scepter octarine_core hydras_breath dc_trident satanic","gloves boots_of_elves power_treads","moonlit_fletching sunburst_quiver moonstrider_saddle starcallers_sight"),
	},
	muerta={
		path("Gunslinger","muerta_gunslinger",2486,0.8,"treads_of_ermacor","greater_crit hydras_breath mjollnir dc_ballista devastator mask_of_madness","gloves blades_of_attack robe","deadeye_flintlocks veilwalkers_shroud gatling_core lightning_hands"),
		path("Pierce the Veil","muerta_pierce_the_veil",2099,0.8,"power_treads","greater_crit hydras_breath mjollnir dc_ballista devastator mask_of_madness","gloves blades_of_attack robe","veilwalkers_shroud deadeye_flintlocks gatling_core lightning_hands"),
		path("Dead Shot","muerta_dead_shot",765,-4.4,"power_treads","greater_crit hydras_breath mjollnir dc_ballista devastator mask_of_madness","gloves blades_of_attack robe","deadeye_flintlocks veilwalkers_shroud restless_round gatling_core"),
		path("The Calling","muerta_the_calling",693,-0.2,"treads_of_ermacor","greater_crit hydras_breath mjollnir dc_ballista devastator mask_of_madness","gloves blades_of_attack robe","revenant_charm veilwalkers_shroud deadeye_flintlocks restless_round"),
	},
	oracle={
		path("False Promise","oracle_false_promise",870,3.3,"guardian_greaves","octarine_core dc_spell_prism wind_waker ultimate_scepter dc_trickster_cloak dc_arcanists_armor","wizard_hat wind_lace void_stone","false_prophets_manuscripts pyromancers_flint fatespinners_threads wheel_of_fortune"),
		path("Purifying Flames","oracle_purifying_flames",484,-1.1,"guardian_greaves","octarine_core wind_waker dc_spell_prism ultimate_scepter dc_trickster_cloak dc_arcanists_armor","wizard_hat void_stone wind_lace","pyromancers_flint false_prophets_manuscripts fatespinners_threads wheel_of_fortune"),
		path("Fate's Edict","oracle_fates_edict",358,nil,"guardian_greaves","octarine_core wind_waker dc_spell_prism ultimate_scepter dc_trickster_cloak dc_arcanists_armor","wizard_hat void_stone wind_lace","fatespinners_threads false_prophets_manuscripts pyromancers_flint wheel_of_fortune"),
		path("Fortune's End","oracle_fortunes_end",384,-4.7,"guardian_greaves","octarine_core dc_spell_prism wind_waker ultimate_scepter dc_trickster_cloak dc_trident","wizard_hat void_stone wind_lace","wheel_of_fortune false_prophets_manuscripts pyromancers_flint fatespinners_threads"),
	},
	shredder={
		path("Chakram","shredder_chakram",2996,4.6,"guardian_greaves","kaya_and_sange wind_waker octarine_core dc_arcanists_armor bloodstone ultimate_scepter","wizard_hat ring_of_basilius arcane_boots","warped_saw barbed_plate nishai_totem death_ward"),
		path("Reactive Armor","shredder_reactive_armor",828,-6.2,"guardian_greaves","ultimate_scepter kaya_and_sange dc_arcanists_armor wind_waker octarine_core bloodstone","wizard_hat ring_of_basilius arcane_boots","barbed_plate warped_saw nishai_totem whirlwind_rig"),
		path("Timber Chain","shredder_timber_chain",569,-4.4,"guardian_greaves","kaya_and_sange octarine_core wind_waker dc_arcanists_armor ultimate_scepter bloodstone","wizard_hat ring_of_basilius arcane_boots","lifeline_chain whirlwind_rig warped_saw barbed_plate"),
		path("Whirling Death","shredder_whirling_death",1279,-4.5,"guardian_greaves","octarine_core kaya_and_sange wind_waker dc_spell_prism dc_arcanists_armor ultimate_scepter","wizard_hat ring_of_basilius arcane_boots","whirlwind_rig warped_saw nishai_totem barbed_plate"),
	},
	snapfire={
		path("Lil' Shredder","snapfire_lil_shredder",17300,1.6,"treads_of_ermacor","greater_crit dc_ballista satanic watchers_gaze hydras_breath desolator","blades_of_attack belt_of_strength gloves","spread_shooter dragon_shells moon_glaive autocannon"),
	},
	sniper={
		path("Headshot","sniper_headshot",3981,-0.3,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista mjollnir moon_shard","gloves blades_of_attack boots_of_elves","flak_bombs drum_magazine training_scope gatling_core"),
		path("Take Aim","sniper_take_aim",3506,0.9,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista mjollnir moon_shard","gloves blades_of_attack boots_of_elves","drum_magazine training_scope flak_bombs gatling_core"),
		path("Assassinate","sniper_assassinate",2341,-1.1,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista ultimate_scepter mjollnir","gloves blades_of_attack boots_of_elves","training_scope flak_bombs drum_magazine gatling_core"),
		path("Shrapnel","sniper_shrapnel",2175,0.1,"treads_of_ermacor","greater_crit hydras_breath satanic dc_ballista mjollnir moon_shard","gloves blades_of_attack boots_of_elves","flak_bombs training_scope drum_magazine gatling_core"),
	},
	spirit_breaker={
		path("Charge of Darkness","spirit_breaker_charge_of_darkness",1245,-0.5,"phase_boots","ultimate_scepter octarine_core dc_trident wind_waker ristuls_devotion cyclone","blades_of_attack chainmail phase_boots","frenzied_whistle imperators_regalia heavy_dice planeshifting_gauntlets"),
		path("Greater Bash","spirit_breaker_greater_bash",747,-1.6,"phase_boots","ultimate_scepter dc_trident octarine_core ristuls_devotion wind_waker cyclone","blades_of_attack chainmail phase_boots","heavy_dice frenzied_whistle imperators_regalia planeshifting_gauntlets"),
		path("Bulldoze","spirit_breaker_bulldoze",555,1.1,"phase_boots","ultimate_scepter dc_trident octarine_core wind_waker ristuls_devotion dc_spell_prism","blades_of_attack chainmail phase_boots","imperators_regalia frenzied_whistle heavy_dice proximity_mine"),
		path("Nether Strike","spirit_breaker_nether_strike",359,nil,"phase_boots","ultimate_scepter octarine_core dc_trident ristuls_devotion wind_waker dc_quickening_charm","blades_of_attack chainmail phase_boots","planeshifting_gauntlets heavy_dice frenzied_whistle imperators_regalia"),
	},
	techies={
		path("Proximity Mines","techies_land_mines",536,-0.2,"guardian_greaves","octarine_core wind_waker dc_spell_prism ultimate_scepter dc_trident dc_quickening_charm","void_stone wind_lace wizard_hat","bombastic_ordnance spare_coil cluster_charge death_ward"),
		path("Sticky Bomb","techies_sticky_bomb",450,-2,"dc_force_boots","octarine_core wind_waker dc_trident dc_spell_prism ultimate_scepter dc_quickening_charm","void_stone wind_lace wizard_hat","cluster_charge bombastic_ordnance spare_coil death_ward"),
		path("Reactive Tazer","techies_reactive_tazer",338,nil,"dc_force_boots","octarine_core wind_waker dc_spell_prism dc_trident ultimate_scepter dc_arcanists_armor","void_stone wind_lace wizard_hat","spare_coil cluster_charge bombastic_ordnance medic_spring"),
		path("Blast Off!","techies_suicide",257,nil,"dc_boots_of_bearing","octarine_core wind_waker dc_spell_prism dc_trident ultimate_scepter dc_quickening_charm","wind_lace fluffy_hat wizard_hat","medic_spring bombastic_ordnance cluster_charge spare_coil"),
	},
	troll_warlord={
		path("Fervor","troll_warlord_fervor",2095,3,"treads_of_ermacor","greater_crit satanic watchers_gaze sange_and_yasha butterfly mjollnir","blades_of_attack lifesteal gloves","rage_band blade_dance tag_team hypnotic_salts"),
		path("Battle Trance","troll_warlord_battle_trance",1918,4.5,"berserkers_sabatons","greater_crit satanic watchers_gaze sange_and_yasha butterfly mjollnir","blades_of_attack lifesteal gloves","rage_band hypnotic_salts tag_team blade_dance"),
		path("Berserker's Rage","troll_warlord_berserkers_rage",1021,3.8,"berserkers_sabatons","greater_crit satanic watchers_gaze sange_and_yasha butterfly mjollnir","blades_of_attack lifesteal gloves","rage_band tag_team blade_dance hypnotic_salts"),
		path("Whirling Axes (Melee)","troll_warlord_whirling_axes",2915,-6.8,"treads_of_ermacor","ultimate_scepter greater_crit satanic dc_spell_prism ristuls_devotion watchers_gaze","blades_of_attack gloves lifesteal","berserkers_kit trick_hatchets berserkers_blood hypnotic_salts"),
	},
	ursa={
		path("Fury Swipes","ursa_fury_swipes",1518,2.7,"treads_of_ermacor","greater_crit satanic echo_sabre bfury watchers_gaze ultimate_scepter","blades_of_attack lifesteal gloves","bear_scouts_sash sharp_shredders dirty_claws rampage_paws"),
		path("Enrage","ursa_enrage",719,-2.2,"treads_of_ermacor","greater_crit ultimate_scepter satanic echo_sabre ristuls_devotion dc_spell_prism","blades_of_attack lifesteal gloves","rampage_paws bear_scouts_sash dirty_claws sharp_shredders"),
		path("Overpower","ursa_overpower",575,-2.4,"treads_of_ermacor","greater_crit satanic bfury ultimate_scepter watchers_gaze echo_sabre","blades_of_attack lifesteal gloves","sharp_shredders bear_scouts_sash rampage_paws dirty_claws"),
		path("Earthshock","ursa_earthshock",419,nil,"treads_of_ermacor","greater_crit satanic ultimate_scepter echo_sabre dc_spell_prism ristuls_devotion","blades_of_attack gloves lifesteal","dirty_claws rampage_paws bear_scouts_sash sharp_shredders"),
	},
	venomancer={
		path("Snakekiss","venomancer_snakekiss",1011,3.1,"dc_boots_of_bearing","octarine_core wind_waker dc_trident ultimate_scepter dc_trickster_cloak dc_spell_prism","wind_lace ring_of_regen fluffy_hat","serpent_locket spiteblood_gland miasma_fang fatal_bonds"),
		path("Noxious Plague","venomancer_noxious_plague",972,0.7,"dc_boots_of_bearing","ultimate_scepter octarine_core wind_waker dc_spell_prism dc_trident bloodstone","wind_lace void_stone ring_of_regen","spiteblood_gland miasma_fang serpent_locket fatal_bonds"),
		path("Plague Ward","venomancer_plague_ward",920,-3.9,"dc_boots_of_bearing","octarine_core wind_waker ultimate_scepter dc_spell_prism dc_trident dc_quickening_charm","wind_lace ring_of_regen void_stone","nesting_urn miasma_fang spiteblood_gland serpent_locket"),
		path("Venomous Gale","venomancer_venomous_gale",517,-0.3,"dc_boots_of_bearing","octarine_core ultimate_scepter wind_waker dc_trident dc_spell_prism bloodstone","wind_lace ring_of_regen void_stone","miasma_fang spiteblood_gland serpent_locket fatal_bonds"),
	},
	void_spirit={
		path("Astral Step","void_spirit_astral_step",1820,2.4,"treads_of_ermacor","dc_trident greater_crit octarine_core ultimate_scepter satanic dc_spell_prism","belt_of_strength gloves power_treads","dimensional_blade aether_echoes reverberating_gloves nishai_totem"),
		path("Resonant Pulse","void_spirit_resonant_pulse",1089,-0.8,"treads_of_ermacor","dc_trident greater_crit ultimate_scepter satanic octarine_core dc_spell_prism","gloves belt_of_strength power_treads","reverberating_gloves dimensional_blade aether_echoes nishai_totem"),
		path("Aether Remnant","void_spirit_aether_remnant",821,-2.6,"treads_of_ermacor","dc_trident greater_crit octarine_core ultimate_scepter dc_spell_prism satanic","gloves belt_of_strength power_treads","aether_echoes dimensional_blade reverberating_gloves fire_remnant"),
		path("Dissimilate","void_spirit_dissimilate",742,-1.6,"treads_of_ermacor","dc_trident greater_crit octarine_core ultimate_scepter satanic dc_spell_prism","belt_of_strength gloves power_treads","dimensional_blade aether_echoes rift_aid_kit reverberating_gloves"),
	},
	windrunner={
		path("Focus Fire","windrunner_focusfire",5136,3.7,"power_treads","greater_crit satanic hydras_breath dc_ballista mjollnir watchers_gaze","belt_of_strength gloves power_treads","scattering_prism bladed_fletchettes kazurai_katana sunbreeze_twine"),
		path("Windrun","windrunner_windrun",1787,-3,"power_treads","greater_crit hydras_breath satanic dc_ballista mjollnir watchers_gaze","gloves belt_of_strength power_treads","bladed_fletchettes scattering_prism kazurai_katana behemoths_sinew"),
		path("Powershot","windrunner_powershot",1009,-8.5,"power_treads","greater_crit hydras_breath satanic dc_ballista mjollnir dc_trident","belt_of_strength gloves power_treads","behemoths_sinew scattering_prism bladed_fletchettes sunbreeze_twine"),
	},
}

-- The network can supply rankings only. Skill names, ability prefixes, roles
-- and all executable behavior remain in the installed version.
local B=scope.B
local embedded=B.meta_routes
B.embedded_stamp="20261220145538"
-- The feed and tools/battlepass.py use stable catalog IDs. Display rank
-- changes independently and must not renumber the next update's IDs.
local order={
	axe={1,4,2,3},
	dark_seer={1,3,2,4},
	largo={2,1,3,4},
	lina={1,2,4,3},
	oracle={1,2,4,3},
	shredder={1,3,4,2},
}
B.meta_routes={}
for hero,list in pairs(embedded) do
	local ranked={}
	for i=1,#list do
		local id=order[hero] and order[hero][i] or i
		ranked[i]=list[id]
		ranked[i].wire_index=id
	end
	B.meta_routes[hero]=ranked
end
local function checksum(bytes)
	local a,b=1,0
	for i=1,#bytes do
		a=(a+bytes:byte(i))%65521
		b=(b+a)%65521
	end
	return b*65536+a
end

function B.decode_meta(body)
	if type(body)~="string" or #body>48000 or body:sub(-1)~="\n" then return end
	local stamp,hash,data=body:match("^DCMETA2|(%d+)|(%d+)\n(.+)$")
	if not stamp or #stamp~=14 or stamp<"20261217000000" or checksum(data)~=tonumber(hash) then return end
	local expect,out={},{}
	for hero,rows in pairs(embedded) do
		expect[hero]={}
		out[hero]={}
		for i,row in ipairs(rows) do expect[hero][i]=row end
	end
	local function valid(group,rel)
		local seen={}
		for _,key in ipairs(group) do
			local item=rel and "item_dark_carnival_relic_"..key or key
			local d=scope.ITEM_DATA[item]
			if seen[key] or not scope.ITEM_IDS[item] then return false end
			if rel then
				if not B.relic_builds[key] then return false end
			elseif not d or not d.c or d.c<=0 or key:find("^item_recipe_") or key:find("^item_dark_carnival_") then
				return false
			end
			seen[key]=true
		end
		return true
	end
	for line in data:gmatch("([^\n]*)\n") do
		local hero,index,prefix,n,delta,boot,core,open,relics=line:match(
			"^([a-z0-9_]+)|(%d+)|([a-z0-9_]+)|(%d+)|([%d%._%-]+)|([a-z0-9_]+)|([a-z0-9_ ]+)|([a-z0-9_ ]+)|([a-z0-9_ ]+)$")
		local row=expect[hero] and expect[hero][tonumber(index)]
		local skill=row and row.prefix==prefix and row.skill
		n=tonumber(n)
		local diff=tonumber(delta)
		if not skill or not n or n<1 or n>100000000 or (delta~="_" and (not diff or math.abs(diff)>100)) then return end
		if boot=="_" then boot=nil end
		local r=path(skill,prefix,n,diff,boot,core,open,relics)
		r.wire_index=tonumber(index)
		local shoes=r.boot and scope.ITEM_DATA[r.boot]
		if (boot and not (shoes and shoes.boots and scope.ITEM_IDS[r.boot]))
			or #r.items<4 or #r.items>6 or #r.opening~=3 or #r.relics<2 or #r.relics>4
			or not valid(r.items) or not valid(r.opening) or not valid(r.relics,true) then return end
		expect[hero][tonumber(index)]=nil
		out[hero][#out[hero]+1]=r
	end
	for _,remaining in pairs(expect) do if next(remaining) then return end end
	return out,stamp
end
end
