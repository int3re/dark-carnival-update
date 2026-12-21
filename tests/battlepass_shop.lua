-- Feed the real item/modifier reader, card scorer and budget simulation.
-- No calls to the in-game buyer or network. A case is one fresh shop.
return function(s,B,hero,sh,reset,ability,snapshot)
    local routes=B.meta_routes
    local fresh=false
    if snapshot then
        local data,stamp=B.decode_meta(snapshot)
        assert(data and stamp>=B.embedded_stamp,"invalid or stale build feed")
        fresh=stamp>B.embedded_stamp
        if not fresh then
            for key,rows in pairs(routes) do
                for i,base in ipairs(rows) do
                    local r=data[key][i]
                    for _,field in ipairs({"skill","prefix","n","delta","boot","wire_index"}) do
                        assert(r[field]==base[field],key.."/"..field)
                    end
                    for _,field in ipairs({"items","opening","relics"}) do
                        assert(table.concat(r[field]," ")==table.concat(base[field]," "),key.."/"..field)
                    end
                end
            end
        end
        B.meta_routes=data
    end
    local view={data={games=1136,build_path={}},path={},items={}}
    local oldmode,oldskills=s.ui.build_mode:Get(),hero.abilities
    local melee=" axe dark_seer dawnbreaker kez kunkka largo legion_commander marci mars shredder spirit_breaker ursa void_spirit "
    local ns="item_dark_carnival_affix_"
    local pool={}
    local function signals(r)
        if pool[r.prefix] then return pool[r.prefix] end
        -- One spelling for the level and another for the stats in the event.
        local pre=ns..r.prefix:gsub("bushwhack","bushwack")
        local ids={}
        for name in pairs(s.ITEM_IDS) do
            if name==pre or name:sub(1,#pre+1)==pre.."_" then ids[#ids+1]=name end
        end
        table.sort(ids)
        assert(ids[1],pre)
        pool[r.prefix]={ids[1],ids[2]}
        return pool[r.prefix]
    end
    local function start(h,r,mode,round,equipped)
        reset()
        hero.name="npc_dota_hero_"..h.."_dc"
        hero.abilities={}
        hero.ranged=not melee:find(" "..h.." ",1,true)
        sh.round_num,sh.run_stage=round,"combat_"..round.."_shop"
        B.branch,B.loadout_cache=nil,nil
        s.ui.build_mode:Set(mode)
        B.build_rules()
        for i,id in ipairs(equipped or {}) do hero.items[i]=ability(id) end
        if r then
            local it=ability("item_branches")
            hero.items[0]=it
            hero.mod_list={{name="modifier_item_dark_carnival_relic_"..r.relics[1]}}
            local v=B.run_vector({[it.idx]=signals(r)})
            assert(v.held[r.relics[1]] and #v.affixes==#signals(r),h)
        end
        local prof=s.hero_profile(view)
        local st=s.inventory_state(prof,view,false)
        st.money=13500
        local c=B.shop_context(prof,view)
        B.prepare_route(c,st)
        return c,st
    end
    local function card(id,st,c,slot)
        local d=s.ITEM_DATA[id]
        local o={item=id,price=d.c,slot=slot or 0,parts={},augments={}}
        for j,key in ipairs(B.recipe_parts(id,st.counts)) do
            o.parts[j]={item=key,index=j-1,price=s.ITEM_DATA[key] and s.ITEM_DATA[key].c or 1,
                recipe=key:find("^item_recipe_")~=nil}
        end
        if not o.parts[1] then o.parts[1]={item=id,index=0,price=d.c,recipe=false} end
        B.card_option(o,c.prof,view,st)
        o.gain,o.replaced=B.shop_gain(o,st,c)
        if o.cost>st.money and not o.defer and not B.saving_value(o,c,st.money) then o.defer="horizon" end
        return o
    end
    local function pick(c,st,cards)
        local job={view=view,ctx=c,specials={scrolls={}}}
        local sim=B.sim_state(st)
        local step=B.plan_shop(cards,st.money,sim,c.prof,job)
        for i=1,16 do if step() then break end end
        local money=st.money
        for _,o in ipairs(job.picked) do
            money=money-o.cost
            assert(money>=0 and not o.defer and B.plan_allows(c,o),o.item)
        end
        assert(money==job.left and money==sim.money)
        return job.picked[1],sim
    end
    local function boot_cards(h,r,mode,why)
        local b=r.boot
        local first,part
        if b=="item_berserkers_sabatons" then first,part="item_phase_boots","item_armlet"
        elseif b=="item_guardian_greaves" then first,part="item_arcane_boots","item_mekansm"
        elseif b=="item_treads_of_ermacor" then first,part="item_power_treads","item_dc_vambrace"
        elseif b=="item_dc_boots_of_bearing" then first,part="item_dc_tranquil_boots","item_ancient_janggo"
        elseif b=="item_dc_force_boots" then first,part="item_boots","item_force_staff"
        else return end
        local c,st=start(h,r,mode,7,{first})
        c.income,c.boss=1800,true
        st.money=300
        local o=card(part,st,c,1)
        assert(B.priority_part(c,o)==b and B.saving_value(o,c,300),why..part)
        local shop,by=s.shop,s.buyer
        local offers,counts,state,prev=shop.offers,shop.counts,shop.state,shop.strategy
        local send,final,next_at,tries=B.send_lock_item,B.is_final_shop,by.pin_next,by.pin_tries
        local enabled=s.ui.auto_pin:Get()
        s.ui.auto_pin:Set(true)
        B.is_final_shop=function() return false end
        by.pin_next,by.pin_tries=0,{}
        shop.offers,shop.counts,shop.state,shop.strategy={o},st.counts,st,c
        B.send_lock_item=function(slot,id,want) return want and slot==1 and id==part end
        assert(B.manage_pins(300) and o.pinned,why.."lost "..part.." "..tostring(o.defer))
        B.send_lock_item,B.is_final_shop,by.pin_next,by.pin_tries=send,final,next_at,tries
        shop.offers,shop.counts,shop.state,shop.strategy=offers,counts,state,prev
        s.ui.auto_pin:Set(enabled)
        st.money=4800
        local upgrade=card(part,st,c)
        assert(pick(c,st,{upgrade})==upgrade,why.."missed "..part)
        local finished,bag=start(h,r,mode,9,{b})
        assert(not B.boot_step(finished,upgrade,bag.counts),why.."completed boots")
        if not finished.six.required[part] then
            assert(not pick(finished,bag,{card(part,bag,finished)}),why.."bought "..part.." twice")
        end
    end
    local function route_cards(h,r,mode,why)
        local c,st=start(h,r,mode,7)
        local p=c.six
        assert(p.route==r,why.."unexpected path "..p.route.skill)
        if p.meta.item_satanic==2 and p.meta.item_vladmir then
            local both,inv=start(h,r,mode,8,{"item_greater_crit"})
            local first,second=card("item_satanic",inv,both,1),card("item_vladmir",inv,both,2)
            local got,sim=pick(both,inv,{first,second})
            assert(got and not (sim.counts.item_vladmir and sim.counts.item_satanic),why.."bought both")
            assert(B.pin_group(both,first.item)=="lifesteal" and B.pin_group(both,second.item)=="lifesteal")
            local with_aura,bag=start(h,r,mode,8,{"item_vladmir","item_greater_crit"})
            local sat=card("item_satanic",bag,with_aura)
            assert(not with_aura.six.meta.item_satanic and not pick(with_aura,bag,{sat}),why.."duplicate Satanic")
            assert(not B.can_reserve_part(sat,{sat},false,with_aura,bag.counts) and not B.late_mask(with_aura,sat,1830),why.."late mask")
            local with_sat,gear=start(h,r,mode,8,{"item_satanic"})
            assert(not with_sat.six.meta.item_ristuls_devotion and not with_sat.six.meta.item_vladmir,why.."duplicate aura")
            local v=card("item_vladmir",gear,with_sat)
            assert(not pick(with_sat,gear,{v}) and not B.sustain_conflict(c,v,{item_lifesteal=1}),why.."loose mask")
            assert(not B.plan_allows(c,v,gear.counts) and not B.plan_allows(c,sat,bag.counts),why.."simulated purchase")
        end
        local function open_part(held,part)
            if not (p.meta[held]==2 and p.meta[part]) then return end
            local nextc,bag=start(h,r,mode,9,{held})
            local o=card(part,bag,nextc)
            if nextc.six.required[part] then
                assert(pick(nextc,bag,{o})==o,why.."still need "..part.." after "..held)
                assert(B.plan_keep(nextc,part,{[held]=1,[part]=1}),why.."sold useful part")
            else
                assert(not pick(nextc,bag,{o}),why.."unused "..part.." after "..held)
            end
        end
        open_part("item_dc_ballista","item_dragon_lance")
        open_part("item_hydras_breath","item_dragon_lance")
        open_part("item_octarine_core","item_soul_booster")
        open_part("item_bloodstone","item_soul_booster")
        open_part("item_kaya_and_sange","item_kaya")
        open_part("item_wind_waker","item_cyclone")
        open_part("item_dc_spell_prism","item_dc_quickening_charm")
        open_part("item_watchers_gaze","item_desolator")
        if p.meta.item_dc_apex or p.meta.item_mask_of_madness==2 then
            local item=p.meta.item_dc_apex and "item_dc_vambrace" or "item_mask_of_madness"
            local nextc,bag=start(h,r,mode,8,{item})
            local o=card(r.boot,bag,nextc)
            assert(pick(nextc,bag,{o})==o,why.."boot conflict "..item)
            if item=="item_dc_vambrace" then open_part(r.boot,item) end
        end
    end
    local heroes,count,offers,parts,starts,mixed=0,0,0,0,0,0
    local profiles={}
    local function check(h,expected,mode,seeded)
        local seed=seeded and expected or nil
        local c,st=start(h,seed,mode,7)
        local p=assert(c.six,h)
        local r=p.route
        local why=h.."/"..expected.skill.."/"..mode.." "
        -- A later feed can share its lead souvenir between different builds.
        if not fresh or not seed then assert(r==expected,why..r.skill) end
        assert(p.flexible and #p.slots>=4 and #p.slots<=6,why)
        for _,row in ipairs(p.slots) do
            assert((row.id==r.boot or c.prof.bias.meta_index[row.id]) and row.reason~="fallback",why..row.id)
        end
        if #p.slots<6 then
            for id,grade in pairs(p.meta) do
                if grade==2 then assert(p.by[id] or p.path[id],why.."unfilled "..id) end
            end
        end
        if seeded then profiles[r]=true end
        local list={table.unpack(r.items)}
        list[#list+1]=r.boot
        local first,affordable
        for _,id in ipairs(list) do
            local o=card(id,st,c)
            local got=pick(c,st,{o})
            if got then
                assert(got==o and not B.route_skip(o),why..id)
                if first then affordable=affordable or id else first=id end
                offers=offers+1
            elseif not fresh then
                assert((id=="item_satanic" and o.defer=="sustain") or
                    (id=="item_moon_shard" and o.tag=="late_only_ms"),why..id.." "..tostring(o.defer or o.tag))
            end
        end
        assert(first and affordable,why.."cannot start")
        -- A very attractive off-route card and an earlier unaffordable goal
        -- must not prevent a later, affordable item from being purchased.
        local a,b=card(first,st,c),card(affordable,st,c)
        if a.cost<b.cost then a,b=b,a end
        local lure
        for _,id in ipairs({"item_butterfly","item_dagon","item_bfury","item_heart","item_radiance"}) do
            if not p.meta[id] then lure=id;break end
        end
        st.money=b.cost
        local bad=card(assert(lure),st,c,0)
        bad.cost=1
        bad.worth=function() return 100000 end
        bad.gain=B.shop_gain(bad,st,c)
        assert(bad.gain<0,why..lure)
        local wanted=card(b.item,st,c,2)
        local got,sim=pick(c,st,{bad,card(a.item,st,c,1),wanted})
        assert(got and got.kind==nil and got.cost<=st.money and p.meta[got.item]==2,why..wanted.item)
        assert(B.same_count(sim.counts,got.item)>0 and B.same_count(st.counts,got.item)==0,why.."simulation")
        mixed=mixed+1
        st.money=13500
        for id,grade in pairs(p.meta) do
            local row=s.ITEM_DATA[id]
            if grade==1 and row.parts and #row.parts>0 then
                local o=card(id,st,c)
                local chosen=pick(c,st,{o})
                if id=="item_yasha" and h=="oracle" then
                    assert(not chosen,why.."speculative Yasha")
                    local fin,bag=start(h,seed,mode,11,{"item_kaya_and_sange"})
                    local yasha=card(id,bag,fin)
                    assert(pick(fin,bag,{yasha})==yasha,why.."last Trident sword")
                    c,st=start(h,seed,mode,7)
                else
                    assert(chosen==o,why..id.." "..tostring(o.tag))
                end
                parts=parts+1
            end
        end
        local opening,bag=start(h,seed,mode,2)
        bag.money=3500
        for _,id in ipairs(r.opening) do
            if opening.six.required[id] then
                local o=card(id,bag,opening)
                assert(pick(opening,bag,{o})==o,why.."opening "..id)
                starts=starts+1
            end
        end
        if not fresh and p.meta.item_satanic==2 then
            local late,bag2=start(h,seed,mode,11,{"item_greater_crit","item_power_treads"})
            local mask=card("item_satanic",bag2,late)
            assert(pick(late,bag2,{mask})==mask,why.."physical core")
            late.share=0.05
            local blocked=card("item_satanic",bag2,late)
            assert(not pick(late,bag2,{blocked}) and blocked.defer=="sustain",why.."low hit share")
        end
    end
    for h,paths in pairs(B.meta_routes) do
        heroes=heroes+1
        count=count+#paths
        for mode=0,1 do
            check(h,paths[1],mode,false)
            for _,r in ipairs(paths) do
                check(h,r,mode,true)
                if profiles[r] then
                    local why=h.."/"..r.skill.."/"..mode.." "
                    boot_cards(h,r,mode,why)
                    route_cards(h,r,mode,why)
                end
            end
        end
    end
    if not fresh then
        local c,st=start("ursa",nil,1,2)
        local before=s.shop.strategy
        s.shop.strategy={six={flexible=true,meta={},required={},open={},by={},path={},counts={}}}
        st.money=920
        local treads=card("item_power_treads",st,c)
        local part=pick(c,st,{treads})
        assert(part and part.kind=="part" and part.item==treads.item and part.cost<=st.money,
            "old shop blocked a starter from the current plan")
        s.shop.strategy=before
        st.money=1400
        local band,bracer=card("item_wraith_band",st,c),card("item_bracer",st,c,1)
        local chosen,sim=pick(c,st,{band,bracer})
        assert(chosen and not (sim.counts.item_wraith_band and sim.counts.item_bracer),"mixed Vambrace pairs")
        local hood=B.pick_meta("hoodwink",{affixes={"hoodwink_bushwack_total_damage","hoodwink_bushwack_trap_radius"}})
        assert(hood.prefix=="hoodwink_bushwhack")
        local held={stomping_metronome=true}
        for _,id in ipairs({"largo_fight_song","largo_healing_song"}) do
            assert(B.pick_meta("largo",{held=held,affixes={id}}).prefix==id)
        end
    end
    local selected=0
    for _ in pairs(profiles) do selected=selected+1 end
    assert(heroes==31 and count==117 and mixed==296)
    if not fresh then assert(selected==count) end
    io.stdout:write(string.format("4.1.13: %d/%d paths, boot pins, shared parts and exclusive purchases OK\n",selected,count))
    reset()
    hero.abilities=oldskills
    s.ui.build_mode:Set(oldmode)
    B.meta_routes,B.branch,B.loadout_cache=routes,nil,nil
    B.build_rules()
    io.stdout:write(string.format("4.1.11: %d heroes, %d paths, %d mixed shops, %d direct purchases, %d intermediates, %d starters OK\n",
        heroes,count,mixed,offers,parts,starts))
end
