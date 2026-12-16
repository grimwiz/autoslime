script "autoslime.ash";
since r29000;
// helpers shared with autokol and the other auto scripts (autokol's repo), such as the hoverboard's daily count
import <autokol/autokol_common.ash>

// autoslime: spends turns in your clan's Slime Tube the way a good clanmate would.
//   1. Coated in Slime: the tube's debuff hits you at the start of every fight, in the tube or anywhere else, for
//      a share of your max HP that grows as its turns run down (1% with 10 left, 81% with 6, 290% with 3).
//      Shrugging can't remove it; a chamois from The Bucket by the tube can. autoslime works out the next hit
//      before every fight and wipes the slime off when it would take more than 80% of your HP, and once more
//      at the end of the run so it doesn't follow you into other fights. The first fight on a fresh coat (after a
//      wipe, or with none) is at no more than +autoslime_lowML (default 100) ML: that meets the weakest slime, which
//      always puts a chamois back and coats you for 10 turns (11 at +0), so the hits stay small for longer. The
//      fights after it go back up to autoslime_maxML (the two-outfit cycle of SoftwareGuy's SlimeTubeSG.ash).
//   2. Slime resistance: wears the gear with the most of it (and the HP to take the hits) for each fight.
//   3. Engulfed!: tickles the uvula (once a player per instance; KoLmafia labels it "+1 rusty -> slime-covered
//      item conversion") and never squeezes the gall bladder (that raises the tube's ML for everyone).
//   4. The conversion: a tickle lets one rusty item become slime-covered, for whoever in the clan wears one first,
//      so the etiquette is to use only your own. It happens in a fight: a slime "blasts you with a massive loogie
//      that sticks to your <item>, pulls it off of you", and when you defeat that slime you get the slime-covered
//      one (lose or run away and the item is gone). Each slime attack has a chance, so after your tickle autoslime
//      wears the rusty item and uses a seal tooth (1 damage, kept) on the slime until the loogie takes it, then
//      kills it. 2026-10-30 and 2026-11-16 failed: the first killed every slime before it attacked, the second
//      took the item off after the tickle.
//   5. Mother Slime: never fights her. When she's up it says so once in /slimetube and stops.
//
// Usage (KoLmafia command line):
//   autoslime          fight in the tube until the next slime hit would be too much
//   autoslime N        the same, at most N turns
//   autoslime status   show the tube, your tickle, the debuff and your slime gear, without adventuring
//
// Clan rules (Not Dead Yet): Full Member rank, be in chat on /slimetube and /clan, and boss loot goes to anyone
// who hasn't had any in the past 2 instances (the dungeon masters hand it out).

// ---------------------------------------------------------------- logging and settings
// Settings are ordinary KoLmafia properties, changed with "set autoslime_<name> = <value>".

void sl_info(string msg)
{
	print("[autoslime] " + msg, "blue");
}

void sl_warn(string msg)
{
	print("[autoslime] " + msg, "red");
}

string sl_setting(string name, string fallback)
{
	string value = get_property("autoslime_" + name);
	return value == "" ? fallback : value;
}

string[string] sl_savedPrefs;

void sl_overrideProperty(string prop, string value)
{
	if(!(sl_savedPrefs contains prop))
	{
		sl_savedPrefs[prop] = get_property(prop);
	}
	set_property(prop, value);
}

void sl_restoreProperties()
{
	foreach prop, value in sl_savedPrefs
	{
		set_property(prop, value);
	}
	clear(sl_savedPrefs);
}

int sl_owned(item it)
{
	return item_amount(it) + closet_amount(it) + storage_amount(it) + display_amount(it) + equipped_amount(it);
}

// ---------------------------------------------------------------- the tube and its raid log

// the picture on clan_slimetube.php: 0-9 as the tube fills up, 10 when Mother Slime is waiting, -1 if closed
int sl_stage()
{
	string page = visit_url("clan_slimetube.php");
	if(page.contains_text("tube_boss"))
	{
		return 10;
	}
	matcher m = create_matcher("slimetube/[^\"']*?(\\d+)\\.gif", page);
	return m.find() ? m.group(1).to_int() : -1;
}

record sl_log
{
	int kills;	//slimes defeated by the clan this instance
	int myKills;
	int tickles;
	int squeezes;
	boolean myTickle;
	boolean motherDead;
};

// clan_raidlogs.php, <div id='SlimeTube'>, lines like "Name (#123) defeated a Slime Tube monster (5 turns)"
sl_log sl_readLog()
{
	sl_log log;
	string page = visit_url("clan_raidlogs.php");
	matcher div = create_matcher("<div id='SlimeTube'>(.+?)</div>", page);
	if(!div.find())
	{
		return log;
	}
	string me = "(#" + my_id() + ")";
	foreach i, line in div.group(1).split_string("<br>")
	{
		int turns = 1;
		matcher t = create_matcher("\\(([\\d,]+) turns?\\)", line);
		if(t.find())
		{
			turns = t.group(1).to_int();
		}
		boolean mine = line.contains_text(me);
		if(line.contains_text("defeated  Mother Slime") || line.contains_text("defeated Mother Slime"))
		{
			log.motherDead = true;
		}
		else if(line.contains_text("defeated a") && !line.contains_text("defeated by"))
		{
			log.kills += turns;
			if(mine)
			{
				log.myKills += turns;
			}
		}
		else if(line.contains_text("tickled"))
		{
			log.tickles += turns;
			log.myTickle = log.myTickle || mine;
		}
		else if(line.contains_text("squeezed"))
		{
			log.squeezes += turns;
		}
	}
	return log;
}

// ---------------------------------------------------------------- Coated in Slime
// The hit at the start of each fight is a share of your maximum HP set by the debuff's turns left (it grows as
// they run down), less your slime resistance. The table is from relay_slime.ash (twistedmage/assorted-kol-scripts)
// and matches 2026-10-30's hits: 12, 85, 254, 557 at 10, 9, 8, 7 turns left on about 1,270 max HP and +1 resistance.

float sl_slimeShare(int turnsLeft)
{
	float[int] share;
	share[0] = 0.0;
	share[1] = 5.3333490;
	share[2] = 4.0014678;
	share[3] = 2.9021937;
	share[4] = 2.0164264;
	share[5] = 1.3243979;
	share[6] = 0.8055476;
	share[7] = 0.4383466;
	share[8] = 0.2000367;
	share[9] = 0.0662078;
	share[10] = 0.0100000;
	return share[max(0, min(10, turnsLeft))];
}

// the slime hit at the start of your next fight
int sl_nextHit()
{
	float resisted = (100.0 - elemental_resistance($element[slime])) / 100.0;
	return ceil(my_maxhp() * sl_slimeShare(have_effect($effect[Coated in Slime])) * resisted);
}

boolean sl_tooMuch(int hit)
{
	return hit >= my_maxhp() * sl_setting("hitShare", "0.8").to_float();
}

// Does the bucket refill as slimes die? Each wipe compares the count with the last wipe's and with how many
// slimes the clan killed in between (same instance only), and keeps a running total in autoslime_bucketEvidence
// ("chamois back,slimes killed").
void sl_bucketEvidence(int count)
{
	int kills = sl_readLog().kills;
	string[int] last = get_property("autoslime_bucketAt").split_string(",");
	if(count(last) == 2 && last[0] != "" && kills >= last[1].to_int())
	{
		int back = count - last[0].to_int() + 1;	//+1: the chamois this wipe took
		int killed = kills - last[1].to_int();
		string[int] total = get_property("autoslime_bucketEvidence").split_string(",");
		int totalBack = back + (count(total) == 2 ? total[0].to_int() : 0);
		int totalKilled = killed + (count(total) == 2 ? total[1].to_int() : 0);
		set_property("autoslime_bucketEvidence", totalBack + "," + totalKilled);
		sl_info("Since your last wipe the clan killed " + killed + " slimes and " + back + " chamois went back in the bucket. So far: "
			+ totalBack + " back for " + totalKilled + " kills.");
	}
	set_property("autoslime_bucketAt", count + "," + kills);
}

// The Bucket by the tube: a chamois wipes the debuff off (KoLmafia can't shrug it), free. It's shared by the clan,
// so autoslime leaves the last autoslime_bucketReserve (default 200) for others; the count left is shown after each
// wipe and remembered for the day in _autoslime_bucketLeft. On 2026-10-30 it went 1,717 -> 1,721 across 5 kills and 1 wipe, so
// it looks like slime kills put chamois back.
boolean sl_chamois()
{
	if(have_effect($effect[Coated in Slime]) == 0)
	{
		return true;
	}
	string known = get_property("_autoslime_bucketLeft");
	int reserve = sl_setting("bucketReserve", "200").to_int();
	if(known != "" && known.to_int() <= reserve)
	{
		sl_warn("The bucket had only " + known + " chamois last time; leaving them for the clan (autoslime_bucketReserve = " + reserve + ").");
		return false;
	}
	int turnsBefore = my_turncount();
	string page = visit_url("clan_slimetube.php?action=chamois");
	matcher left = create_matcher("There (?:are|is) ([\\d,]+) chamoi", page);
	boolean counted = left.find();
	if(counted)
	{
		set_property("_autoslime_bucketLeft", left.group(1).to_int().to_string());
	}
	if(have_effect($effect[Coated in Slime]) > 0)
	{
		sl_warn("The chamois didn't wipe off the slime.");
		return false;
	}
	sl_info("Wiped off the slime with a chamois" + (counted ? " (" + left.group(1) + " left in the bucket)" : "")
		+ (my_turncount() > turnsBefore ? "; it took a turn." : "."));
	if(counted)
	{
		sl_bucketEvidence(left.group(1).to_int());
	}
	return true;
}

// ---------------------------------------------------------------- slime gear and rusty items

item[item] sl_slimeVersions()
{
	//best first: +2 slime resistance each, then +200 HP
	item[item] m;
	m[$item[rusty compass]] = $item[slime-covered compass];
	m[$item[rusty metal greaves]] = $item[slime-covered greaves];
	m[$item[rusty diving helmet]] = $item[slime-covered helmet];
	m[$item[rusty old lantern]] = $item[slime-covered lantern];
	m[$item[rusty chain necklace]] = $item[slime-covered necklace];
	return m;
}

item[int] sl_rustyOrder()
{
	item[int] order;
	foreach it in $items[rusty compass, rusty metal greaves, rusty diving helmet, rusty old lantern, rusty chain necklace]
	{
		order[count(order)] = it;
	}
	return order;
}

// the rusty item to wear in for a slime-covered one: you have it, can wear it now, and don't own the result yet.
// Whether you can wear the result doesn't matter: it's kept, and the stats come (base 200 for most of them, which
// a new ascension won't have).
item sl_rustyToConvert()
{
	item[item] versions = sl_slimeVersions();
	foreach i, rusty in sl_rustyOrder()
	{
		item slimed = versions[rusty];
		if(item_amount(rusty) + closet_amount(rusty) + equipped_amount(rusty) > 0 && can_equip(rusty) && sl_owned(slimed) == 0)
		{
			return rusty;
		}
	}
	return $item[none];
}

// Slime resistance first; then +ML up to autoslime_maxML (default 200): each kill counts its monster level against
// the tube's 400,000 and gives more stats, and the slimes still die in a hit or two. Max HP hardly matters: the
// slime hits are a share of it. Each 100 ML takes a turn off Coated in Slime, so a few more chamois, but every kill
// puts one back. Damage keeps it that way: without it, two rave whistles (+10 ML each, a Moxie ranged weapon) replaced
// a Seal Clubber's legendary club, and Furious Wallop fell from about 370 damage to 100. "effective" keeps to a
// weapon your class hits with (melee for Muscle, ranged for Moxie), and the damage term picks the strong one.
// low: the fight on a fresh coat, with +ML only up to autoslime_lowML.
void sl_wearGear(item rusty, boolean low)
{
	string damage = my_primestat() == $stat[Mysticality] ? "1 spell damage" : "1 weapon damage, +effective";
	string cap = low ? sl_setting("lowML", "100") : sl_setting("maxML", "200");
	string spec = sl_setting("maximize", "100 slime resistance, 5 ml " + cap + " max, " + damage
		+ ", 0.3 mainstat, 0.1 hp");
	if(rusty != $item[none])
	{
		if(item_amount(rusty) == 0 && closet_amount(rusty) > 0)
		{
			take_closet(1, rusty);
		}
		spec += ", +equip " + rusty;
	}
	maximize(autokol_hoverboardGear(spec), false);
}

// Accordion Thief songs you can hold at once, and how many you have now
int sl_songLimit()
{
	return (boolean_modifier("Four Songs") ? 4 : 3) + numeric_modifier("Additional Song").to_int();
}

int sl_songs()
{
	int songs = 0;
	foreach eff in my_effects()
	{
		if(eff.to_skill().song)
		{
			songs += 1;
		}
	}
	return songs;
}

// Free +ML from buff skills you know (the maximizer finds them; potions and gear are left out), cast while you're
// under autoslime_maxML. Accordion Thief songs only when one song slot stays free for The Ode to Booze, which
// autosea diet wants when it drinks.
void sl_mlBuffs()
{
	int cap = sl_setting("maxML", "200").to_int();
	if(numeric_modifier("Monster Level") >= cap)
	{
		return;
	}
	int songLimit = sl_songLimit();
	foreach i, boost in maximize("ml " + cap + " max", 0, 0, true, false)
	{
		skill sk = boost.skill;
		if(sk == $skill[none] || boost.score <= 0 || !have_skill(sk) || numeric_modifier("Monster Level") >= cap)
		{
			continue;
		}
		if(sk.song)
		{
			int songs = sl_songs();
			int keep = have_skill($skill[The Ode to Booze]) && have_effect($effect[Ode to Booze]) == 0 ? 1 : 0;
			if(songs + keep >= songLimit)
			{
				continue;
			}
		}
		if(my_mp() < mp_cost(sk))
		{
			restore_mp(mp_cost(sk));
		}
		if(my_mp() >= mp_cost(sk))
		{
			use_skill(1, sk);
		}
	}
}


// The fight on a fresh coat: Ur-Kel's Aria of Annoyance comes off if you're still over autoslime_lowML with the
// low-ML gear on (shrugging a song is free; sl_mlBuffs casts it again for the fights after). Other +ML effects stay.
void sl_lowerMl()
{
	int cap = sl_setting("lowML", "100").to_int();
	if(numeric_modifier("Monster Level") > cap && have_effect($effect[Ur-Kel's Aria of Annoyance]) > 0)
	{
		cli_execute("uneffect Ur-Kel's Aria of Annoyance");
	}
	int ml = numeric_modifier("Monster Level").to_int();
	sl_info("Fresh coat of slime: this fight is at +" + ml + " ML" + (ml > cap ? ", still over autoslime_lowML (" + cap
		+ ") from effects autoslime doesn't remove, so a shorter coat and maybe no chamois back." : " for a long coat and a chamois back."));
}

// ---------------------------------------------------------------- status

void sl_status()
{
	int stage = sl_stage();
	if(stage < 0)
	{
		sl_warn("Couldn't see the Slime Tube. It may be closed, or you may not have the clan rank to enter.");
	}
	else
	{
		sl_info("The tube: " + (stage >= 10 ? "Mother Slime is waiting" : "stage " + stage + " of 10") + ".");
	}
	sl_log log = sl_readLog();
	sl_info("This instance: the clan has defeated " + log.kills + " slimes (you " + log.myKills + "). Tickles " + log.tickles
		+ ", squeezes " + log.squeezes + (log.motherDead ? ". Mother Slime is dead." : "."));
	int coated = have_effect($effect[Coated in Slime]);
	if(coated == 0)
	{
		sl_info("Coated in Slime: none. The first tube fight starts it.");
	}
	else
	{
		int next = sl_nextHit();
		sl_info("Coated in Slime: " + coated + " turns left. Your next fight anywhere starts with a hit of about " + next
			+ " against your " + my_maxhp() + " max HP" + (sl_tooMuch(next) ? ": too much, so autoslime wipes it off with a chamois first." : "."));
	}
	sl_info("Slime resistance worn now: " + numeric_modifier("Slime Resistance").to_int() + " (" + elemental_resistance($element[slime]).to_int()
		+ "% off each hit). Monster level: +" + numeric_modifier("Monster Level").to_int() + " (autoslime aims for up to +" + sl_setting("maxML", "200")
		+ ", and at most +" + sl_setting("lowML", "100") + " on a fresh coat).");
	string[int] gear;
	foreach it in $items[chamoisole, crown-shaped beanie, poodle skirt, hopping socks, letterman's jacket,
		slime-covered compass, slime-covered greaves, slime-covered helmet, slime-covered lantern, slime-covered necklace]
	{
		if(sl_owned(it) > 0)
		{
			gear[count(gear)] = it + (can_equip(it) ? "" : " (stats too low to wear)");
		}
	}
	string list = "";
	foreach i, s in gear
	{
		list += (list == "" ? "" : "; ") + s;
	}
	sl_info("Slime gear you own: " + (list == "" ? "none" : list) + ".");
	item rusty = sl_rustyToConvert();
	if(rusty == $item[none])
	{
		sl_info("No rusty item to convert that you could wear afterwards.");
	}
	else if(!log.myTickle)
	{
		sl_info("Next to convert: " + rusty + ". After your Engulfed! tickle this instance, autoslime wears it and lets a slime take it.");
	}
	else if(get_property("autoslime_converted").to_boolean())
	{
		sl_info("Your tickle this instance has converted an item. Next instance, after your tickle: " + rusty + ".");
	}
	else
	{
		sl_info("You've tickled this instance: autoslime wears " + rusty + " and seal-tooths each slime until it takes it.");
	}
}

// ---------------------------------------------------------------- adventuring

// The Ode to Booze from a buffbot, for characters without the skill, as VeracityMeatFarm does: Buffy (free), then
// Testudinata (1 Meat), then Noblesse Oblige (15 Meat), up to 2 minutes each. Only out of Ronin and Hardcore
// (can_interact): until then KoL refuses buffs from other players. If none answers, no more asking today.
record sl_buffbot
{
	string name;
	string command;
};

sl_buffbot[int] SL_ODE_BOTS = {
	1 : new sl_buffbot("Buffy", "send to buffy || The Ode to Booze"),
	2 : new sl_buffbot("Testudinata", "csend 1 meat to Testudinata"),
	3 : new sl_buffbot("Noblesse Oblige", "csend 15 meat to Noblesse Oblige")
};

boolean sl_buffbotOde()
{
	if(have_skill($skill[The Ode to Booze]) || !can_interact() || !sl_setting("buffbotOde", "true").to_boolean()
		|| get_property("_autoslime_buffbotOdeFailed").to_boolean())
	{
		return false;
	}
	foreach i, bot in SL_ODE_BOTS
	{
		if(!is_online(bot.name))
		{
			sl_info(bot.name + " is not online.");
			continue;
		}
		sl_info("Asking " + bot.name + " for The Ode to Booze.");
		cli_execute(bot.command);
		for w from 1 to 12
		{
			waitq(10);
			refresh_status();
			if(have_effect($effect[Ode to Booze]) > 0)
			{
				return true;
			}
		}
		sl_info("No answer from " + bot.name + " in 2 minutes.");
	}
	sl_warn("No buffbot gave The Ode to Booze; drinking without it for the rest of today.");
	set_property("_autoslime_buffbotOdeFailed", "true");
	return false;
}

// The tube's own food and drink are mediocre (2-3 adventures each), so they're only for their buffs: one slimy
// sweetbreads for Grimace and one slimy fermented bile bladder for Bilious (+1 slime resistance and +25 ML each,
// 20 turns), when that buff has run out and there are enough adventures left to use most of it. Better food and
// drink fill the rest of the stomach and liver.
void sl_slimeBuffs()
{
	if(my_adventures() < sl_setting("buffMinAdventures", "15").to_int())
	{
		return;
	}
	//eatsilent and drinksilent: KoLmafia's "eat without Milk of Magnesium?" and "drink without Ode?" questions stop
	//the script until someone answers them, and neither is worth it for one small slime food or drink
	if(have_effect($effect[Grimace]) == 0 && item_amount($item[slimy sweetbreads]) > 0 && fullness_limit() > my_fullness())
	{
		eatsilent(1, $item[slimy sweetbreads]);
	}
	if(have_effect($effect[Bilious]) == 0 && item_amount($item[slimy fermented bile bladder]) > 0 && inebriety_limit() > my_inebriety())
	{
		//The Ode to Booze if a song slot is free (it's +1 adventure, and lasts for the diet's drinks later)
		if(have_skill($skill[The Ode to Booze]) && have_effect($effect[Ode to Booze]) == 0 && sl_songs() < sl_songLimit())
		{
			if(my_mp() < mp_cost($skill[The Ode to Booze]))
			{
				restore_mp(mp_cost($skill[The Ode to Booze]));
			}
			if(my_mp() >= mp_cost($skill[The Ode to Booze]))
			{
				use_skill(1, $skill[The Ode to Booze]);
			}
		}
		else if(!have_skill($skill[The Ode to Booze]) && have_effect($effect[Ode to Booze]) == 0 && sl_songs() < sl_songLimit())
		{
			sl_buffbotOde();
		}
		drinksilent(1, $item[slimy fermented bile bladder]);
	}
}

// the rusty item being converted this run, and how many fights it has had to be taken
item sl_convertRusty = $item[none];
int sl_convertFights = 0;

// the combat filter while converting: a seal tooth (1 damage) each round, so the slime keeps attacking, until one
// of its attacks takes the rusty item; then your usual combat (an empty answer) kills it, which gives the
// slime-covered item. Also hands over to your combat when HP gets low or the fight drags on.
string sl_convertFilter(int round, monster enemy, string text)
{
	if(sl_convertRusty == $item[none] || equipped_amount(sl_convertRusty) == 0 || text.contains_text("massive loogie"))
	{
		return "";
	}
	if(round >= sl_setting("convertRounds", "15").to_int() || my_hp() < my_maxhp() / 3 || item_amount($item[seal tooth]) == 0)
	{
		return "";
	}
	return have_skill($skill[Ambidextrous Funkslinging]) ? "item seal tooth, none" : "item seal tooth";
}

// out of adventures even after "autosea diet": say what room is left
void sl_outOfAdventures()
{
	int full = fullness_limit() - my_fullness();
	int drunk = inebriety_limit() - my_inebriety();
	int spleen = spleen_limit() - my_spleen_use();
	if(full + drunk + spleen > 0)
	{
		sl_info("Out of adventures, with " + full + " fullness, " + drunk + " drunkenness and " + spleen
			+ " spleen still free, but autosea diet found nothing worth eating or drinking for it.");
	}
	else
	{
		sl_info("Out of adventures, and your stomach, liver and spleen are full.");
	}
}

boolean sl_turn()
{
	int stage = sl_stage();
	if(stage < 0)
	{
		sl_warn("Couldn't see the Slime Tube. It may be closed, or you may not have the clan rank to enter.");
		return false;
	}
	if(stage >= 10)
	{
		if(!get_property("_autoslime_bossAnnounced").to_boolean())
		{
			chat_clan("Mother Slime is waiting in the Slime Tube.", "slimetube");
			set_property("_autoslime_bossAnnounced", "true");
		}
		sl_info("Mother Slime is waiting. autoslime doesn't fight her; that's for the clan to arrange.");
		return false;
	}
	sl_slimeBuffs();
	sl_log log = sl_readLog();
	//the rusty item goes on only after your own tickle (another clanmate's is theirs to use), and stays on until a
	//slime takes it or autoslime_convertFights fights pass without that (someone else may have used the tickle)
	//one tickle converts one item: autoslime_converted is set when it's used, and cleared in a new instance (no tickle yet)
	if(!log.myTickle)
	{
		set_property("autoslime_converted", "false");
	}
	item rusty = log.myTickle && !get_property("autoslime_converted").to_boolean()
		&& sl_convertFights < sl_setting("convertFights", "5").to_int() ? sl_rustyToConvert() : $item[none];
	if(rusty != $item[none] && item_amount($item[seal tooth]) == 0 && !retrieve_item(1, $item[seal tooth]))
	{
		sl_warn("No seal tooth (it keeps the slime attacking without killing it), so no conversion this run.");
		sl_convertFights = 999;
		rusty = $item[none];
	}
	item slimed = rusty == $item[none] ? $item[none] : sl_slimeVersions()[rusty];
	int before = slimed == $item[none] ? 0 : sl_owned(slimed);
	//a fresh coat (none yet, or wiped): this fight is the low-ML one
	boolean low = have_effect($effect[Coated in Slime]) == 0;
	sl_wearGear(rusty, low);
	if(low)
	{
		sl_lowerMl();
	}
	else
	{
		sl_mlBuffs();
	}
	if(rusty != $item[none] && equipped_amount(rusty) == 0)
	{
		sl_warn("Couldn't put on " + rusty + "; fighting without it.");
	}
	int next = sl_nextHit();	//with the gear on: slime resistance and max HP both count
	if(sl_tooMuch(next))
	{
		if(!sl_chamois())
		{
			sl_info("Coated in Slime would hit for about " + next + " against your " + my_maxhp() + " max HP, and it couldn't be wiped off. Stopping.");
			return false;
		}
		sl_wearGear(rusty, true);
		sl_lowerMl();
		next = sl_nextHit();
	}
	if(have_effect($effect[Beaten Up]) > 0)
	{
		cli_execute("uneffect Beaten Up");
	}
	if(have_effect($effect[Beaten Up]) > 0)
	{
		sl_warn("You're Beaten Up (" + have_effect($effect[Beaten Up]) + " turns) and KoLmafia couldn't remove it. Remove it, or spend those turns without fighting, then run autoslime again.");
		return false;
	}
	//the slimes' own attacks, with all that ML: stop rather than trade blows with something that can hurt
	int worst = 0;
	foreach i, mon in get_monsters($location[The Slime Tube])
	{
		if(!mon.boss)
		{
			worst = max(worst, expected_damage(mon));
		}
	}
	if(worst * 3 >= my_maxhp() * 0.5)
	{
		sl_warn("At +" + numeric_modifier("Monster Level").to_int() + " ML the slimes can hit for about " + worst + " a round against your "
			+ my_maxhp() + " max HP. Stopping: lower autoslime_maxML.");
		return false;
	}
	restore_hp(my_maxhp());
	if(my_hp() <= next + 50)
	{
		sl_warn("Couldn't heal enough for the next slime hit (HP " + my_hp() + ", hit about " + next + ").");
		return false;
	}

	int turnsBefore = my_turncount();
	autokol_hoverboardCount();
	sl_convertRusty = equipped_amount(rusty) > 0 ? rusty : $item[none];
	boolean ok = adv1($location[The Slime Tube], -1, sl_convertRusty == $item[none] ? "" : "sl_convertFilter");
	sl_convertRusty = $item[none];
	boolean engulfed = get_property("lastEncounter") == "Engulfed!";
	if(have_effect($effect[Beaten Up]) > 0)
	{
		sl_warn("Beaten up in the tube. Stopping.");
		return false;
	}
	if(!ok && !engulfed && my_turncount() == turnsBefore)
	{
		sl_warn("The adventure in the Slime Tube didn't happen. KoLmafia's reason is in the CLI just above.");
		return false;
	}
	if(slimed != $item[none] && sl_owned(slimed) > before)
	{
		sl_info("A slime took your " + rusty + " and gave it back as a " + slimed + ". That uses your tickle: the next "
			+ "rusty item waits for your tickle in the next instance.");
		set_property("autoslime_converted", "true");
	}
	else if(engulfed)
	{
		sl_info("Engulfed!: tickled the uvula.");
	}
	else if(rusty != $item[none])
	{
		if(sl_owned(rusty) == 0 && equipped_amount(rusty) == 0)
		{
			set_property("autoslime_converted", "true");	//the tickle's conversion is spent either way
			sl_warn("A slime took your " + rusty + " but no " + slimed + " came back (the fight wasn't won?). Stopping.");
			return false;
		}
		sl_convertFights += 1;
		if(sl_convertFights >= sl_setting("convertFights", "5").to_int())
		{
			sl_warn("No slime took your " + rusty + " in " + sl_convertFights + " fights. Someone may have used this instance's "
				+ "tickle; fighting on without it.");
		}
	}
	return true;
}

void sl_run(int maxTurns)
{
	int start = my_turncount();
	int stuck = 0;
	while(maxTurns < 0 || my_turncount() - start < maxTurns)
	{
		if(my_adventures() == 0)
		{
			cli_execute("autosea diet");	//eat and drink rather than stop (autosea fills the organs for every auto script)
		}
		if(my_adventures() == 0)
		{
			sl_outOfAdventures();
			break;
		}
		int before = my_turncount();
		if(!sl_turn())
		{
			break;
		}
		stuck = my_turncount() == before ? stuck + 1 : 0;
		if(stuck >= 3)
		{
			sl_warn("Three steps in a row spent no turn. Stopping so it doesn't spin.");
			break;
		}
	}
	sl_info("Spent " + (my_turncount() - start) + " turns.");
}

void main(string... args)
{
	string joined = "";
	foreach i, a in args
	{
		joined += " " + a;
	}
	string[int] words = (joined == "" ? "" : joined.substring(1)).to_lower_case().split_string(" ");
	if(words[0] == "status")
	{
		sl_status();
		return;
	}
	if(words[0] != "" && words[0].to_int() <= 0)
	{
		sl_warn("Usage: autoslime [turns] | autoslime status");
		return;
	}
	int turns = words[0] == "" ? -1 : words[0].to_int();
	try
	{
		sl_overrideProperty("choiceAdventure326", "0");	//Mother Slime: stop, never fight her
		sl_overrideProperty("choiceAdventure337", "1");	//Engulfed!: tickle the uvula, never squeeze
		sl_run(turns);
		//it hits in every fight, anywhere, and grows as it runs down: wipe it if you've turns left to fight with today.
		//With none left it stays for the next autoslime, which carries on the cycle and wipes only when it must.
		if(have_effect($effect[Coated in Slime]) > 0 && my_adventures() > 0 && sl_setting("wipeAtEnd", "true").to_boolean())
		{
			sl_chamois();
		}
	}
	finally
	{
		sl_restoreProperties();
	}
}
