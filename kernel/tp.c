/* Implementation of the transfer protocol for networked Xconq.
   Copyright (C) 1996-2000 Stanley T. Shebs.
   Copyright (C) 2005 Eric A. McDonald.

Xconq is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.  See the file COPYING. */

/* This is the implementation of the high-level protocol. */

#include "conq.h"
#include "kernel.h"
#include "kpublic.h"

#include <ctype.h>
#include <errno.h>
#include <limits.h>

extern long randstate;

/* Bounded integer parsing for untrusted network packets.  On failure the
   input pointer is always advanced (unless already at the terminator) so
   callers cannot spin forever on malformed input. */

static int
tp_next_long(const char **sp, long *out)
{
    const char *s;
    char *end;
    long v;

    if (sp == NULL)
      return FALSE;
    s = (*sp != NULL) ? *sp : "";
    while (isspace((unsigned char) *s))
      ++s;
    if (*s == '\0') {
	*sp = s;
	return FALSE;
    }
    errno = 0;
    v = strtol(s, &end, 10);
    if (end == s) {
	*sp = s + 1;
	return FALSE;
    }
    *sp = end;
    if (errno == ERANGE)
      return FALSE;
    if (out != NULL)
      *out = v;
    return TRUE;
}

static int
tp_next_int(const char **sp, int *out)
{
    long v;

    if (!tp_next_long(sp, &v))
      return FALSE;
    if (v < INT_MIN || v > INT_MAX)
      return FALSE;
    if (out != NULL)
      *out = (int) v;
    return TRUE;
}

static int
tp_get_int(char **strp, int *out)
{
    const char *p = (strp != NULL && *strp != NULL) ? *strp : "";

    if (tp_next_int(&p, out)) {
	if (strp != NULL)
	  *strp = (char *) p;
	return TRUE;
    }
    if (strp != NULL)
      *strp = (char *) p;
    return FALSE;
}

static int
tp_parse_ints(const char **sp, int *vals, int max)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    int n = 0;

    while (n < max) {
	while (isspace((unsigned char) *p))
	  ++p;
	if (*p == '\0')
	  break;
	if (!tp_next_int(&p, &vals[n]))
	  break;
	++n;
    }
    if (sp != NULL)
      *sp = p;
    return n;
}

static int
tp_at_end(const char *p)
{
    if (p == NULL)
      return TRUE;
    while (isspace((unsigned char) *p))
      ++p;
    return *p == '\0';
}

/* Parse exactly count integers, rejecting missing, extra, or malformed
   tokens.  On success the input pointer is advanced past the values. */

static int
tp_parse_exact_ints(const char **sp, int *vals, int count)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    int i;

    if (count < 0)
      return FALSE;
    for (i = 0; i < count; ++i) {
	if (!tp_next_int(&p, &vals[i])) {
	    if (sp != NULL)
	      *sp = p;
	    return FALSE;
	}
    }
    if (!tp_at_end(p)) {
	if (sp != NULL)
	  *sp = p;
	return FALSE;
    }
    if (sp != NULL)
      *sp = p;
    return TRUE;
}

/* Parse a single integer and require that nothing follows it. */

/* Parse all integers in the input, rejecting malformed tokens and more
   than max values.  Returns TRUE on success and stores the count. */

static int
tp_parse_int_list(const char **sp, int *vals, int max, int *countp)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    int n = 0;

    if (max < 0)
      return FALSE;
    for (;;) {
	while (isspace((unsigned char) *p))
	  ++p;
	if (*p == '\0')
	  break;
	if (n >= max)
	  return FALSE;
	if (!tp_next_int(&p, &vals[n]))
	  return FALSE;
	++n;
    }
    if (sp != NULL)
      *sp = p;
    if (countp != NULL)
      *countp = n;
    return TRUE;
}

/* Reject empty strings (when requested), control characters, and
   optionally allow embedded newline/tab whitespace. */

static int
tp_valid_text_ex(const char *s, int allow_empty, int allow_ws)
{
    const unsigned char *p = (const unsigned char *) (s != NULL ? s : "");

    if (!allow_empty && *p == '\0')
      return FALSE;
    for (; *p != '\0'; ++p) {
	if (*p == 127)
	  return FALSE;
	if (*p < 32) {
	    if (allow_ws && (*p == '\n' || *p == '\t'))
	      continue;
	    return FALSE;
	}
    }
    return TRUE;
}

static int
tp_valid_text(const char *s, int allow_empty)
{
    return tp_valid_text_ex(s, allow_empty, FALSE);
}

static int
tp_valid_chat_text(const char *s, int allow_empty)
{
    return tp_valid_text_ex(s, allow_empty, TRUE);
}

static int
tp_parse_one_int(char **strp, int *out)
{
    const char *p = (strp != NULL && *strp != NULL) ? *strp : "";
    int v = 0;

    if (strp == NULL)
      return FALSE;
    if (!tp_parse_exact_ints(&p, &v, 1)) {
	*strp = (char *) p;
	return FALSE;
    }
    *strp = (char *) p;
    if (out != NULL)
      *out = v;
    return TRUE;
}

static int
tp_valid_rid(int rid)
{
    return rid >= 0 && rid <= MAXSIDES;
}

/* Iteration over all remote programs, by rid. */

#define for_all_remotes(rid) \
  for ((rid) = 1; (rid) <= numremotes && (rid) <= MAXSIDES; ++(rid)) \
    if (online[rid])

/* Append formatted text to buf without exceeding size (including NUL). */

static void
tp_appendf(char *buf, size_t size, const char *fmt, ...)
{
    size_t len;
    va_list ap;

    if (buf == NULL || size == 0 || fmt == NULL)
      return;
    len = strlen(buf);
    if (len >= size)
      return;
    va_start(ap, fmt);
    vsnprintf(buf + len, size - len, fmt, ap);
    va_end(ap);
}

static int
tp_scan_integer(const char **sp, long *out)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    unsigned long mag = 0;
    int neg = FALSE, digits = 0;
    unsigned long limit;

    if (*p == '+' || *p == '-') {
	neg = (*p == '-');
	++p;
    }
    while (*p >= '0' && *p <= '9') {
	unsigned int d = (unsigned int) (*p - '0');
	if (mag > (ULONG_MAX - d) / 10UL)
	  return FALSE;
	mag = mag * 10UL + d;
	++digits;
	++p;
    }
    if (digits == 0)
      return FALSE;
    if (*p != '\0' && *p != ' ')
      return FALSE;
    limit = neg ? ((unsigned long) LONG_MAX + 1UL) : (unsigned long) LONG_MAX;
    if (mag > limit)
      return FALSE;
    if (out != NULL) {
	if (neg) {
	    if (mag == (unsigned long) LONG_MAX + 1UL)
	      *out = LONG_MIN;
	    else
	      *out = -(long) mag;
	} else {
	    *out = (long) mag;
	}
    }
    if (sp != NULL)
      *sp = p;
    return TRUE;
}

static int
tp_scan_int(const char **sp, int *out)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    long v = 0;

    if (!tp_scan_integer(&p, &v))
      return FALSE;
    if (v < INT_MIN || v > INT_MAX)
      return FALSE;
    if (out != NULL)
      *out = (int) v;
    if (sp != NULL)
      *sp = p;
    return TRUE;
}

static int
tp_require_space(const char **sp)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";

    if (*p != ' ')
      return FALSE;
    while (*p == ' ')
      ++p;
    if (sp != NULL)
      *sp = p;
    return TRUE;
}

static int
tp_take_space(const char **sp)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";

    if (*p != ' ')
      return FALSE;
    if (sp != NULL)
      *sp = p + 1;
    return TRUE;
}

static int
tp_at_end_spaces(const char *p)
{
    if (p == NULL)
      return TRUE;
    while (*p == ' ')
      ++p;
    return *p == '\0';
}

/* Parse all space-separated integers in a string, rejecting malformed
   tokens, non-space separators, or more than max values. */

static int
tp_parse_int_list_strict(const char **sp, int *vals, int max, int *countp)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";
    int n = 0;

    while (*p != '\0') {
	if (n >= max)
	  return FALSE;
	if (!tp_scan_int(&p, &vals[n]))
	  return FALSE;
	++n;
	if (*p == ' ') {
	    while (*p == ' ')
	      ++p;
	    if (*p == '\0')
	      break;
	} else if (*p == '\0') {
	    break;
	} else {
	    return FALSE;
	}
    }
    if (sp != NULL)
      *sp = p;
    if (countp != NULL)
      *countp = n;
    return TRUE;
}

static int
tp_parse_bound_ints(const char **sp, int *vals, int count)
{
    int n = 0;

    if (count < 0)
      return FALSE;
    if (count == 0)
      return tp_at_end_spaces(sp != NULL ? *sp : NULL);
    if (!tp_parse_int_list_strict(sp, vals, count, &n))
      return FALSE;
    return n == count;
}

static int
tp_parse_bound_long(const char **sp, long *out)
{
    const char *p = (sp != NULL && *sp != NULL) ? *sp : "";

    if (!tp_scan_integer(&p, out) || !tp_at_end_spaces(p))
      return FALSE;
    if (sp != NULL)
      *sp = p;
    return TRUE;
}

static int
tp_valid_flag(int v)
{
    return v == 0 || v == 1;
}

static int
tp_valid_radius(int r)
{
    return r >= 0 && r <= SHRT_MAX;
}

static int
tp_valid_randstate(long rs)
{
    /* Generated random states are in [0, 134455]. */
    return rs >= 0 && rs <= 134455L;
}

static int
tp_valid_action_arg(char t, int arg)
{
    switch (t) {
      case 'n':
      case 'z':
      case 'x':
      case 'y':
      case 'U':
	return TRUE;
      case 'm':
	return (arg == NONMTYPE || is_material_type(arg));
      case 'u':
	return is_unit_type(arg);
      case 't':
	return is_terrain_type(arg);
      case 'd':
	return between(0, arg, NUMDIRS - 1);
      case 'S':
	return side_n(arg) != NULL;
      default:
	return FALSE;
    }
}

static int
tp_valid_task_arg(char t, int arg)
{
    switch (t) {
      case 'u':
	return is_unit_type(arg);
      case 'm':
	return (arg == NONMTYPE || is_material_type(arg));
      case 'd':
	return between(0, arg, NUMDIRS - 1);
      case 'x':
      case 'y':
      case 'z':
	return arg >= SHRT_MIN && arg <= SHRT_MAX;
      case 'c':
	return between(0, arg, 4);
      case 'n':
      case 'U':
	return TRUE;
      default:
	return FALSE;
    }
}

static int
tp_valid_goal_semantics(GoalType gtype, const char *argtypes,
			const short *args, int numargs)
{
    int i;

    if (argtypes == NULL)
      argtypes = "";
    for (i = 0; i < numargs; ++i) {
	switch (argtypes[i]) {
	  case 'x':
	  case 'y':
	  case 'w':
	  case 'h':
	  case 'r':
	  case 'f':
	  case 'u':
	  case 'S':
	  case 'U':
	  case 'm':
	  case 'd':
	  case 'n':
	    break;
	  default:
	    return FALSE;
	}
    }
    if (gtype == GOAL_VICINITY_KNOWN || gtype == GOAL_VICINITY_HELD) {
	if (numargs > 2 && args[2] < 0)
	  return FALSE;
    } else if (gtype == GOAL_POSITIONS_KNOWN) {
	if (numargs > 0 && side_n(args[0]) == NULL)
	  return FALSE;
    } else if (gtype == GOAL_COLONIZE) {
	if (numargs > 0 && !is_unit_type(args[0]))
	  return FALSE;
    } else if (gtype == GOAL_HAS_UNIT_TYPE
	       || gtype == GOAL_HAS_UNIT_TYPE_NEAR) {
	if (numargs > 0 && !is_unit_type(args[0]))
	  return FALSE;
	if (numargs > 1 && args[1] < 0)
	  return FALSE;
	if (gtype == GOAL_HAS_UNIT_TYPE_NEAR && numargs > 4
	    && args[4] < 0)
	  return FALSE;
    } else if (gtype == GOAL_HAS_MATERIAL_TYPE) {
	if (numargs > 0 && !is_material_type(args[0]))
	  return FALSE;
	if (numargs > 1 && args[1] < 0)
	  return FALSE;
    }
    return TRUE;
}

static void
receive_view(char *str)
{
    int sid0 = 0, sid1 = 0, x = 0, y = 0, r = 0, tview = 0, uview = 0;
    int vals[6];
    const char *p = (str != NULL ? str : "");
    Side *side0, *side;

    if (!tp_scan_int(&p, &sid0) || !tp_require_space(&p)) {
	run_warning("Malformed D packet \"%s\", ignoring", str ? str : "");
	return;
    }
    if (strncmp(p, "view ", 5) != 0) {
	run_warning("Malformed D packet \"%s\", ignoring", str ? str : "");
	return;
    }
    p += 5;
    if (!tp_parse_bound_ints(&p, vals, 6)) {
	run_warning("Malformed D packet \"%s\", ignoring", str ? str : "");
	return;
    }
    sid1 = vals[0];  x = vals[1];  y = vals[2];
    r = vals[3];  tview = vals[4];  uview = vals[5];
    side0 = side_n(sid0);
    side = side_n(sid1);
    if (side0 == NULL || side == NULL || sid0 != sid1) {
	run_warning("Invalid side in D packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    if (!in_area(x, y) || !tp_valid_radius(r)
	|| !(tview == UNSEEN
	     || (tview >= 1 && tview <= numttypes)
	     || tview == 1234567)
	|| !tp_valid_flag(uview)) {
	run_warning("Malformed arguments in D packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    paint_view(side, x, y, r, tview, uview);
}

/* Definitions of special characters in the protocol. */

#define STARTPKT '$'
#define ENDPKT '^'
#define ESCAPEPKT '!'

#define STARTPKTESC '%'
#define ENDPKTESC '&'
#define ESCAPEPKTESC '@'

static void broadcast_command_5(const char *cmd, int val, int val2, int val3,
				int val4, int val5);
static void broadcast_side_property(Side *side, const char *prop, int val);
static void broadcast_side_property_2(Side *side, const char *prop, int val,
				      int val2);
static void broadcast_side_str_property(Side *side, const char *prop, const char *val);
static void broadcast_unit_property(Side *side, Unit *unit, const char *prop,
				    int val);
static void broadcast_unit_property_2(Side *side, Unit *unit, const char *prop,
				      int val, int val2);
static void broadcast_unit_property_5(Side *side, Unit *unit, const char *prop,
				      int val, int val2, int val3, int val4,
				      int val5);
static void broadcast_unit_property_6(Side *side, Unit *unit, const char *prop,
				      int val, int val2, int val3, int val4,
				      int val5, int val6);
static void broadcast_unit_str_property(Side *side, Unit *unit, const char *prop,
					const char *val);
static void broadcast_add_task(Unit *unit, int pos, Task *task);
static void broadcast_layer_change(const char *layername, Side *side, int x, int y,
				   int a1, int a2, int a3, int a4);
static void broadcast_packet(char *buf);
static void save_outgoing_packet(int id, const char *inbuf);
static void save_incoming_packet(int id, char *inbuf);
static void remove_chars(char *buf, int n);
static void receive_net_message(char *str);
static void receive_command(char *str);
static void receive_action(char *str);
static void receive_player_prop(char *str);
static void receive_quit(char *str);
static void receive_bugoff(int rid);
static void receive_side_prop(char *str);
static void receive_task(char *str);
static void receive_unit_prop(char *str);
static void receive_world_prop(char *str);
static void receive_run_game(char *str);
static void receive_game_checksum(char *str);
static void receive_error(int id, char *str);
static void receive_remote_program(char *str);
static void receive_chat(char *str);
static void receive_variant_setting(char *str);
static void receive_assignment_setting(char *str);
static void receive_view(char *str);
static int tohex(int x);
static int fromhex(int x);
static int flush_incoming_queue(int lim);
static void send_game_checksum_error(int rid, int my_csum, int master_csum);

static int send_packet(int id, const char *buf);
static void broadcast_game_checksum(void);
static void broadcast_action(Unit *unit, int actee, ActionType atype,
			     int arg0, int arg1, int arg2, int arg3);
void receive_packet(int id, char *buf);
static void add_remote_program(int rid, char *name);
static void download_game_module(int rid);
static void send_remote_id(int rid);
static void send_bugoff(int rid);

static void csum_printf(const char *str, ...);

static int dumped_checksums = FALSE;
static FILE *cfp = NULL;

/* True if we are in the process of flushing the incoming queue. */

int flushing = FALSE;

/* True if we process (and rebroadcast) packets as soon as they are received. */

int process_packets = TRUE;

/* Turns on output of network traffic through notifications. */

int display_traffic = FALSE;

/* This is true if the program expects to host the game and also be the
   master when all the remote programs are hooked up. */

int hosting;

/* This is the total number of programs in the game. */

int numremotes;

int numremotewaiting;

/* The program to which we are currently downloading. */

int tmprid;

char *remote_player_specs[MAXSIDES + 1];

int online[MAXSIDES + 1];

int expecting_ack;

int timeout_warnings = TRUE;

int sendnow;

/* Flag indicating that we're in the middle of downloading. */

int downloading;

char *downloadbuf;

int dlbufend;

long new_randstate;

void (*update_variant_callback)(int which) = NULL;

void (*update_assignment_callback)(int n) = NULL;

int quitter;

/* Flag indicating that we were bounced from an ongoing game. */

int bounced = FALSE;

char *default_player_spec = NULL;

/* Given a specification for the game to be hosted (such as a port
   number), set up to host and return success/failure. */

int
host_the_game(char *hostport)
{
    int i, rslt;
    Player *player;
    extern char *remote_player_specs[MAXSIDES + 1];
    extern int online[MAXSIDES + 1];

    hosting = TRUE;
    /* If we call this before a game is loaded, numsides will be zero
       and this won't do anything, which is what we want. */
    for (i = 0; i < numsides; ++i) {
	if (assignments[i].side && (assignments[i].side)->ingame) {
	    player = assignments[i].player;
	    if (player == NULL)
	      continue;
	    if (player->displayname != NULL) {
		player->rid = 1;
	    } else if (player->name) {
		xconq_set_owned_string(&player->remotewanted, player->name);
	    }
	}
    }
    rslt = open_remote_connection(hostport, hosting);
    if (rslt == 0) {
	hosting = FALSE;
	return FALSE;
    }
    /* As the host, we arbitrarily give ourselves remote id #1. */
    my_rid = master_rid = 1;
    /* Compose a plausible default player spec if necessary. */
    if (default_player_spec == NULL)
      make_default_player_spec();
    /* Record our online and active status. */
    online[my_rid] = TRUE;
    remote_player_specs[my_rid] = copy_string(default_player_spec);
    add_remote_locally(my_rid, default_player_spec);
    numremotes = 1;
    return TRUE;
}

/* Try to join a game at the given host and port. */

int
try_join_game(char *hostport)
{
    int rslt;

    hosting = FALSE;
    rslt = open_remote_connection(copy_string(hostport), hosting);
    /* If failure, return quietly and let caller handle interaction. */
    if (rslt == 0) {
	close_remote_connection(0);
	return FALSE;
    }
    sendnow = TRUE;
    /* Compose a player spec if necessary. */
    if (default_player_spec == NULL)
      make_default_player_spec();
      
#ifdef MACOSX
    /* For mysterious reasons, Mac OSX requires a brief pause here, or
    send_join will fail. Mac OS9 (Classic or Carbon) works fine without
    this hack. */
    {
    	extern int last_ticks;
    	
    	last_ticks = TickCount();
    	while(!n_seconds_elapsed(1));
    }
#endif

    /* Send a join packet and then wait until we're officially added
       to the game. */
    rslt = send_join(default_player_spec);
    sendnow = FALSE;
    if (rslt) {
	master_rid = 1;
	while (my_rid == 0) {
	    /* (should have a timeout just in case) */
	    receive_data(0, MAXPACKETS);
	    /* We received a bugoff message. */
	    if (bounced) {
		close_remote_connection(0);
		/* Reset the flag in case we want to try another host. */
		bounced = FALSE;
		return DONE;
	    }
	}
    } else {
	close_remote_connection(0);
	return FALSE;
    }
    /* We've succeeded in getting connected.  Note that this just
       means that we're in the system of synchronized programs,
       not that we have a side/player in the game. */
    return TRUE;
}

/* If a side is being played from a remote program, we don't need the
   full user interface structure, just make a placeholder that records
   the program's id. */

void
init_remote_ui(Side *side)
{
    if (side->rui == NULL) {
	side->rui = (RUI *) xmalloc(sizeof(RUI));
    }
    /* At present, rui->rid is unused. */
    side->rui->rid = side->player->rid;
}

/* For a new remote program with given remote id and player spec,
   record it locally and also broadcast to all remotes currently
   online. */

void
add_remote_program(int rid, char *name)
{
    int rid2;

    if (!tp_valid_rid(rid) || rid == 0 || name == NULL
	|| !tp_valid_text(name, FALSE) || strlen(name) > BUFSIZE - 8) {
	run_warning("Ignoring remote program with invalid id or spec");
	return;
    }
    numremotes = max(rid, numremotes);
    online[rid] = TRUE;
    /* Inform our new program of all the existing programs. */
    for_all_remotes(rid2) {
	if (rid2 != rid && remote_player_specs[rid2] != NULL) {
	    snprintf(spbuf, BUFSIZE, "p%d %s", rid2, remote_player_specs[rid2]);
	    send_packet(rid, spbuf);
	}
    }
    if (remote_player_specs[rid] != NULL)
      free(remote_player_specs[rid]);
    remote_player_specs[rid] = copy_string(name);
    add_remote_locally(rid, name);
    /* Now broadcast info about the new program to everybody. */
    snprintf(spbuf, BUFSIZE, "p%d %s", rid, name);
    broadcast_packet(spbuf);
}

/* For each remote program (including us), add a player corresponding
   to the spec supplied by that program. */

void
add_remote_players(void)
{
    int rid;
    Player *player;

    for_all_remotes(rid) {
	/* First look for an existing player object that's waiting to
	   be associated with a remote program. */
	player = NULL;
	for_all_players(player) {
	    if (!empty_string(player->name)
		&& strcmp(player->name, "?") == 0)
	      break;
	}
	/* Otherwise create a new player. */
	if (player == NULL)
	  player = add_player();
	if (remote_player_specs[rid] != NULL)
	  parse_player_spec(player, remote_player_specs[rid]);
	canonicalize_player(player);
	player->rid = rid;
    }
}

/* Send a message asking to join the game.  Return TRUE if the host
   actually acknowledged us, FALSE if no response. Note: since send_packet
   waits 30 seconds for each ack, we don't want to get stuck forever here. 
   Instead, we simply return on failure and let the user try to connect once 
   more. */

int
send_join(const char *str)
{
    int successful;

    snprintf(spbuf, BUFSIZE, "j%s", str);
    timeout_warnings = FALSE;
    successful = send_packet(0, spbuf);
    timeout_warnings = TRUE;
    return successful;
}

/* Tell the remote program what its id will be during this game. */

void
send_remote_id(int rid)
{
    snprintf(spbuf, BUFSIZE, "r%d", rid);
    send_packet(rid, spbuf);
}

/* Tell the remote program to bug off. */

void
send_bugoff(int rid)
{
    snprintf(spbuf, BUFSIZE, "B");
    send_packet(rid, spbuf);
    close_remote_connection(rid);
}

void
net_send_chat(int rid, char *str)
{
    if (my_rid == master_rid) {
	send_chat(rid, str);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "c%d %s", rid, str);
	broadcast_packet(spbuf);
    }
}

void
send_version(int rid)
{
    /* In order to guarantee that the kernels can actually stay in
       sync, we require that the program versions match exactly. */
    snprintf(spbuf, BUFSIZE, "V%s", version_string());
    send_packet(rid, spbuf);
}

void
net_set_variant_value(int which, int v1, int v2, int v3)
{
    if (my_rid == master_rid) {
	set_variant_value(which, v1, v2, v3);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "v %d %d %d %d", which, v1, v2, v3);
	broadcast_packet(spbuf);
    }
}

void
net_set_player_advantage(int n, int newadv)
{
    if (my_rid == master_rid) {
	set_player_advantage(n, newadv);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a%d advantage %d", n, newadv);
	broadcast_packet(spbuf);
    }
}

int
net_add_side_and_player(void)
{
    int rslt = -1;

    if (my_rid == master_rid) {
	rslt = add_side_and_player();
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a0 add");
	broadcast_packet(spbuf);
    }
    return rslt;
}

int
net_remove_side_and_player(int s)
{
    int rslt = -1;

    if (my_rid == master_rid) {
	rslt = remove_side_and_player(s);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a%d remove %d", s, s);
	broadcast_packet(spbuf);
    }
    return rslt;
}

void
net_rename_side_for_player(int n, int which)
{
    if (my_rid == master_rid) {
	rename_side_for_player(n, which);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a%d rename %d", n, which);
	broadcast_packet(spbuf);
    }
}

void
net_set_ai_for_player(int n, const char *aitype)
{
    if (my_rid == master_rid) {
	set_ai_for_player(n, aitype);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a%d ai %s", n, (aitype ? aitype : ""));
	broadcast_packet(spbuf);
    }
}

int
net_exchange_players(int n, int n2)
{
    int rslt = -1;

    if (my_rid == master_rid) {
	rslt = exchange_players(n, n2);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "a%d exchange %d", n, n2);
	broadcast_packet(spbuf);
    }
    return rslt;
}

void
net_update_player(Player *player)
{
    snprintf(spbuf, BUFSIZE, "a%d update %s", player->id, player_desig(player));
    broadcast_packet(spbuf);
}

/* Given the id of a remote program that has just connected,
   download our own current state, as a module. */

void
download_game_module(int rid)
{
    int rslt;
    Module *module;

    if (mainmodule == NULL)
      return;
    if (1 /* sending name only */) {
	/* If the module has a filename it is a saved game. */
    	if (!empty_string(mainmodule->filename)) {
		snprintf(spbuf, BUFSIZE, "f %s", mainmodule->filename);
	/* else it is a library module. */
	} else {    	
		snprintf(spbuf, BUFSIZE, "g %s", mainmodule->name);
	}
	send_packet(rid, spbuf);
	/* (should send some sort of state checksum also) */
	return;
    }
    /* The indepside might not have been filled in yet (such as when
       connecting before sides/players have been set up), but we need
       it to be correct before going into write_game_module. */
    if (numtotsides == 0)
      create_side();
    /* Record the rid in a global so the module-writing code knows
       where to send all the packets. */
    tmprid = rid;
    send_packet(rid, "gameModule");
    module = create_game_module("*download*");
    copy_module(module, mainmodule);
    /* This module is not associated with a file. */
    module->filename = NULL;
    /* The module will sent in its entirety, so suppress any attempt
       to load a base module. */
    module->basemodulename = NULL;
    module->compress_tables = TRUE;
    module->compress_layers = TRUE;
    module->def_all = TRUE; /* for now */
    downloading = TRUE;
    rslt = write_game_module(module, NULL);
    downloading = FALSE;
    send_packet(rid, "\neludoMemag\n");
    tmprid = 0;
}

#ifndef MAC
#define DOWNLOADPACKETSIZE 200
#else
#define DOWNLOADPACKETSIZE 40
#endif

static char *notherbuf;

void
add_to_packet(const char *str)
{
    size_t len;

    if (str == NULL)
      str = "";
    len = strlen(str);
    if (notherbuf == NULL) {
	notherbuf = (char *)xmalloc(DOWNLOADPACKETSIZE + 10);
	notherbuf[0] = '\0';
    }
    if (len + strlen(notherbuf) > DOWNLOADPACKETSIZE) {
	/* No room in the packet, send it and start on a new one. */
	send_packet(tmprid, notherbuf);
	notherbuf[0] = '\0';
	/* If the string is long, break it into multiple packets. */
	while (strlen(str) > DOWNLOADPACKETSIZE) {
	    strncpy(notherbuf, str, DOWNLOADPACKETSIZE);
	    notherbuf[DOWNLOADPACKETSIZE] = '\0';
	    send_packet(tmprid, notherbuf);
	    notherbuf[0] = '\0';
	    str += DOWNLOADPACKETSIZE;
	}
    }
    strcat(notherbuf, str);
}

void
flush_write(void)
{
    if (notherbuf != NULL && !empty_string(notherbuf)) {
	send_packet(tmprid, notherbuf);
	notherbuf[0] = '\0';
    }
}

/* Make sure every remote program has the same game that we do. */

void
broadcast_game_module(void)
{
    int rid;

    for_all_remotes(rid) {
	if (rid != my_rid) {
	    download_game_module(rid);
	}
    }
}

void
broadcast_start_game_load(void)
{
    snprintf(spbuf, BUFSIZE, "s");
    broadcast_packet(spbuf);
}

void
broadcast_start_variant_setup(void)
{
    snprintf(spbuf, BUFSIZE, "vSTART");
    broadcast_packet(spbuf);
}

void
broadcast_variants_chosen(void)
{
    /* Once variants have been chosen, programs will advance to making
       trial assignments immediately, so make sure randstates are in
       sync first. */
    snprintf(spbuf, BUFSIZE, "R%ld", randstate);
    broadcast_packet(spbuf); 
    snprintf(spbuf, BUFSIZE, "vOK");
    broadcast_packet(spbuf);
}

void
broadcast_start_player_setup(void)
{
    snprintf(spbuf, BUFSIZE, "aSTART");
    broadcast_packet(spbuf);
}

void
broadcast_players_assigned(void)
{
    snprintf(spbuf, BUFSIZE, "aOK");
    broadcast_packet(spbuf);
}

/* Broadcast the randstate of the peer. */
void
broadcast_randstate(void)
{
    snprintf(spbuf, BUFSIZE, "R%ld", randstate);
    broadcast_packet(spbuf);
}

void
broadcast_game_checksum(void)
{
    snprintf(spbuf, BUFSIZE, "Z%d %d", my_rid, game_checksum());
    broadcast_packet(spbuf); 
}

void
send_game_checksum_error(int rid, int my_csum, int master_csum)
{
    snprintf(spbuf, BUFSIZE, "Echecksum %d %d %d", my_rid, my_csum, master_csum);
    send_packet(rid, spbuf); 
}

time_t last_checksum_time;

int
net_run_game(int maxactions)
{
	int oldsernum, oldstate, sendcheck, oldcsum, newcsum, numdone = 0;
    	time_t now;

	/* Network clients should get out of here. */
	if (my_rid != master_rid)
    	    return 0;
	/* Dont process or rebroadcast any packets for now. */    	  
    	process_packets = FALSE;
	if (numremotes > 0) {
	    oldsernum = g_run_serial_number();
	    oldstate = randstate;
	    /* Send occasional checksums at random times. */
	    sendcheck = FALSE;
	    if (0 /* for now */) {
		time(&now);
		sendcheck = (idifftime(now, last_checksum_time) >= 2);
		if (sendcheck)
		  last_checksum_time = now;
	    }
	    if (sendcheck)
	      broadcast_game_checksum();
	    oldcsum = game_checksum();
	}
	/* This is where the master's real run_game call happens. */
	numdone = run_game(maxactions);
	if (numremotes > 0) {
	    if (numdone > 0) {

		/* This checksum broadcast was the source of all the synch
		errors. It made it possible for the client to send data while
		the host was waiting for an ack that would change the state of
		the game (after rebroadcasting by the host). Since we are at a
		point where the host but not the client has executed run_game
		nothing must be allowed to happen here that will change the
		state of the game. */
#if 0
		snprintf(spbuf, BUFSIZE, "Za%d %d", my_rid, oldcsum);
		broadcast_packet(spbuf);
#endif
		snprintf(spbuf, BUFSIZE, "X%d %d %d", maxactions, oldsernum, oldstate);
		broadcast_packet(spbuf);
		/* This caused the network game to hang on exit. */
		if (!endofgame) {
		    broadcast_game_checksum();
	    	}
	    } else {
		newcsum = game_checksum();
		if (newcsum != oldcsum)
		  notify_all("Checksum changed %d -> %d when numdone == 0",
			      oldcsum, newcsum);
	    }
	}
	/* Turn on packet processing. */
	process_packets = TRUE;
	return numdone;
}

void
net_request_additional_side(char *playerspec)
{
    if (my_rid == master_rid) {
	request_additional_side(playerspec);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "Padd %s", (playerspec ? playerspec : ""));
	broadcast_packet(spbuf);
    }
}

void
net_send_message(Side *side, SideMask sidemask, const char *str)
{
    if (my_rid == master_rid) {
	send_message(side, sidemask, str);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "M%d %d %s", side_number(side), sidemask, str);
	broadcast_packet(spbuf);
    }
}

static void
broadcast_command_5(const char *cmd, int a1, int a2, int a3, int a4, int a5)
{
    snprintf(spbuf, BUFSIZE, "C%s %d %d %d %d %d", cmd, a1, a2, a3, a4, a5);
    broadcast_packet(spbuf);
}

void
net_resign_game(Side *side, Side *side2)
{
    if (my_rid == master_rid) {
	resign_game(side, side2);
    }
    if (numremotes > 0) {
      broadcast_side_property(side, "resign",
			      (side2 ? side_number(side2) : -1));
    }
}

void
net_save_game(char *fname)
{
    char *name;

     /* First save the game locally wherever the user wanted it. */
    write_entire_game_state(fname);
    /* Peel off the path before broadcasting so that standardized
    locations are used to save the network game. */
    name = copy_string(find_name(fname));
    if (my_rid > 0 && my_rid == master_rid) {
   	save_game(name);
   }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "w%s", name);
	broadcast_packet(spbuf);
    }
}

/* Side property tweaking. */

void
net_set_side_name(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_name(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "name", newname);
    }
}

void
net_set_side_longname(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_longname(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "longname", newname);
    }
}

void
net_set_side_shortname(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_shortname(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "shortname", newname);
    }
}

void
net_set_side_noun(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_noun(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "noun", newname);
    }
}

void
net_set_side_pluralnoun(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_pluralnoun(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "pluralnoun", newname);
    }
}

void
net_set_side_adjective(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_adjective(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "adjective", newname);
    }
}

void
net_set_side_emblemname(Side *side, Side *side2, const char *newname)
{
    if (my_rid == master_rid) {
	set_side_emblemname(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "emblemname", newname);
    }
}

void
net_set_side_colorscheme(Side *side, Side *side2, char *newname)
{
    if (my_rid == master_rid) {
	set_side_colorscheme(side, side2, newname);
    }
    if (numremotes > 0)  {
	broadcast_side_str_property(side2, "colorscheme", newname);
    }
}

void
net_finish_turn(Side *side)
{
    if (my_rid == master_rid) {
	finish_turn(side);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "fin", 0);
    }
}

void
net_set_trust(Side *side, Side *side2, int val)
{
    if (my_rid == master_rid) {
	set_trust(side, side2, val);
    }
    if (numremotes > 0)  {
	broadcast_side_property_2(side, "trust", side_number(side2), val);
    }
}

void
net_set_controlled_by(Side *side, Side *side2, int val)
{
    if (my_rid == master_rid) {
	set_controlled_by(side, side2, val);
    }
    if (numremotes > 0)  {
	broadcast_side_property_2(side, "controlledby", side_number(side2), val);
    }
}

void
net_set_autofinish(Side *side, int value)
{
    if (my_rid == master_rid) {
	set_autofinish(side, value);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "af", value);
    }
}

void
net_set_autoresearch(Side *side, int value)
{
    if (my_rid == master_rid) {
	set_autoresearch(side, value);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "ar", value);
    }
}

void
net_set_willing_to_save(Side *side, int flag)
{
    if (my_rid == master_rid) {
	set_willing_to_save(side, flag);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "save", flag);
    }
}

void
net_set_willing_to_draw(Side *side, int flag)
{
    if (my_rid == master_rid) {
	set_willing_to_draw(side, flag);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "draw", flag);
    }
}

void
net_set_side_self_unit(Side *side, Unit *unit)
{
    if (my_rid == master_rid) {
	set_side_self_unit(side, unit);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "self", (unit ? unit->id : 0));
    }
}

void
net_set_side_ai(Side *side, const char *aitype)
{
    if (my_rid == master_rid) {
	set_side_ai(side, aitype);
    }
    if (numremotes > 0)  {
	if (aitype == NULL)
	  aitype = "";
	broadcast_side_str_property(side, "ai", aitype);
    }
}

void
net_set_doctrine(Side *side, const char *spec)
{
    if (my_rid == master_rid) {
	set_doctrine(side, spec);
    }
    if (numremotes > 0)  {
	if (spec == NULL)
	  spec = "";
	broadcast_side_str_property(side, "doctrine", spec);
    }
}

void
net_set_side_research_topic(Side *side, int a)
{
    if (my_rid == master_rid) {
	set_side_research_topic(side, a);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "research_topic", a);
    }
}

void
net_set_side_research_goal(Side *side, int a)
{
    if (my_rid == master_rid) {
	set_side_research_goal(side, a);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "research_goal", a);
    }
}

void
net_set_side_startx(Side *side, int x)
{
    if (my_rid == master_rid) {
	set_side_startx(side, x);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "startx", x);
    }
}

void
net_set_side_starty(Side *side, int y)
{
    if (my_rid == master_rid) {
	set_side_starty(side, y);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "starty", y);
    }
}

#ifdef DESIGNERS

void
net_become_designer(Side *side)
{
    if (my_rid == master_rid) {
	become_designer(side);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "designer", TRUE);
    }
}

void
net_become_nondesigner(Side *side)
{
    if (my_rid == master_rid) {
	become_nondesigner(side);
    }
    if (numremotes > 0)  {
	broadcast_side_property(side, "designer", FALSE);
    }
}

void
net_paint_view(Side *side, int x, int y, int r, int tview, int uview)
{
    if (my_rid == master_rid) {
	paint_view(side, x, y, r, tview, uview);
    }
    if (numremotes > 0)  {
	snprintf(spbuf, BUFSIZE, "D%d view %d %d %d %d %d %d",
		side_number(side), side_number(side), x, y, r, tview, uview);
	broadcast_packet(spbuf);
    }
}

#endif /* DESIGNERS */

static void
broadcast_side_property(Side *side, const char *prop, int val)
{
    if (side == NULL || prop == NULL)
      return;
    snprintf(spbuf, BUFSIZE, "S%d %s %d", side_number(side), prop, val);
    broadcast_packet(spbuf);
}

static void
broadcast_side_property_2(Side *side, const char *prop, int val, int val2)
{
    if (side == NULL || prop == NULL)
      return;
    snprintf(spbuf, BUFSIZE, "S%d %s %d %d", side_number(side), prop, val, val2);
    broadcast_packet(spbuf);
}

static void
broadcast_side_str_property(Side *side, const char *prop, const char *val)
{
    if (side == NULL || prop == NULL)
      return;
    snprintf(spbuf, BUFSIZE, "S%d %s %s", side_number(side), prop,
	     (val ? val : ""));
    broadcast_packet(spbuf);
}

/* Unit property tweaking. */

void
net_set_unit_name(Side *side, Unit *unit, char *newname)
{
    if (my_rid == master_rid) {
	set_unit_name(side, unit, newname);
    }
    if (numremotes > 0) {
	broadcast_unit_str_property(side, unit, "name", newname);
    }
}

void
net_set_unit_plan_type(Side *side, Unit *unit, int type)
{
    if (my_rid == master_rid) {
	set_unit_plan_type(side, unit, type);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "plan", type);
    }
}

void
net_set_unit_asleep(Side *side, Unit *unit, int flag, int recurse)
{
    if (my_rid == master_rid) {
	set_unit_asleep(side, unit, flag, recurse);
    }
    if (numremotes > 0) {
	broadcast_unit_property_2(side, unit, "sleep", flag, recurse);
    }
}

void
net_set_unit_reserve(Side *side, Unit *unit, int flag, int recurse)
{
    if (my_rid == master_rid) {
	set_unit_reserve(side, unit, flag, recurse);
    }
    if (numremotes > 0) {
	broadcast_unit_property_2(side, unit, "resv", flag, recurse);
    }
}

void
net_set_unit_main_goal(Side *side, Unit *unit, Goal *goal)
{
    int gtype = (goal ? (int) goal->type : 0);
    int ga0 = (goal ? goal->args[0] : 0);
    int ga1 = (goal ? goal->args[1] : 0);
    int ga2 = (goal ? goal->args[2] : 0);
    int ga3 = (goal ? goal->args[3] : 0);
    int ga4 = (goal ? goal->args[4] : 0);

    if (my_rid == master_rid) {
	set_unit_main_goal(side, unit, goal);
    }
    if (numremotes > 0) {
	broadcast_unit_property_6(side, unit, "maingoal",
				  gtype, ga0, ga1, ga2, ga3, ga4);
    }
}

void
net_set_unit_curadvance(Side *side, Unit *unit, int a)
{
    if (my_rid == master_rid) {
	set_unit_curadvance(side, unit, a);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "curadvance", a);
    }
}

void
net_set_unit_researchdone(Side *side, Unit *unit, int flag)
{
    if (my_rid == master_rid) {
	set_unit_researchdone(side, unit, flag);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "researchdone", flag);
    }
}

void
net_set_unit_waiting_for_transport(Side *side, Unit *unit, int flag)
{
    if (my_rid == master_rid) {
	set_unit_waiting_for_transport(side, unit, flag);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "waittrans", flag);
    }
}

void
net_wake_unit(Side *side, Unit *unit, int wakeocc)
{
    if (my_rid == master_rid) {
	wake_unit(side, unit, wakeocc);
    }
    if (numremotes > 0) {
	broadcast_command_5("wake-unit", side_number(side), unit->id, wakeocc, 0, 0);
    }
}

void
net_wake_area(Side *side, int x, int y, int n, int occs)
{
    if (my_rid == master_rid) {
	wake_area(side, x, y, n, occs);
    }
    if (numremotes > 0) {
	broadcast_command_5("wake-area", side_number(side), x, y, n, occs);
    }
}

void
net_set_unit_ai_control(Side *side, Unit *unit, int flag, int recurse)
{
    if (my_rid == master_rid) {
	set_unit_ai_control(side, unit, flag, recurse);
    }
    if (numremotes > 0) {
	broadcast_unit_property_2(side, unit, "ai", flag, recurse);
    }
}

int
net_clear_task_agenda(Side *side, Unit *unit)
{
    if (my_rid == master_rid) {
	clear_task_agenda(unit);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "clragenda", 0);
    }
    return 0;
}

int
net_clear_task_outcome(Side *side, Unit *unit)
{
    if (my_rid == master_rid) {
	clear_task_outcome(unit);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "clroutcome", 0);
    }
    return 0;
}

void
net_force_replan(Unit *unit)
{
    if (my_rid == master_rid) {
	force_replan(unit);
    }
    if (numremotes > 0) {
	broadcast_unit_property(unit->side, unit, "forcereplan", 0);
    }
}

int
net_disband_unit(Side *side, Unit *unit)
{
    if (my_rid == master_rid) {
	return disband_unit(side, unit);
    }
    if (numremotes > 0) {
	broadcast_unit_property(side, unit, "disband", 0);
    }
    return 0;
}

void
net_set_formation(Unit *unit, Unit *leader, int x, int y, int dist, int flex)
{
    if (my_rid == master_rid) {
	set_formation(unit, leader, x, y, dist, flex);
    }
    if (numremotes > 0) {
	broadcast_unit_property_5(unit->side, unit, "formation",
				  (leader ? leader->id : 0), x, y, dist, flex);
    }
}

void
net_delay_unit(Unit *unit, int flag)
{
    if (my_rid == master_rid) {
	delay_unit(unit, flag);
    }
    if (numremotes > 0) {
	broadcast_unit_property(unit->side, unit, "delay", flag);
    }
}

#ifdef DESIGNERS

/* A designer can call this to create an arbitrary unit during the game. */

Unit *
net_designer_create_unit(Side *side, int u, int s, int x, int y)
{
    Unit *rslt = NULL;

    if (my_rid == master_rid) {
	rslt = designer_create_unit(side, u, s, x, y);
    }
    if (numremotes > 0) {
	broadcast_command_5("designer-create-unit", side_number(side), 
			    u, s, x, y);
    }
    return rslt;
}

/* Move a unit to a given location instantly, with all sides observing.
   This is for use by designers only! */

int
net_designer_teleport(Unit *unit, int x, int y, Unit *other)
{
    int rslt = 0;

    if (my_rid == master_rid) {
	rslt = designer_teleport(unit, x, y, other);
    }
    if (numremotes > 0) {
	broadcast_command_5("designer-teleport", unit->id, x, y, (other ? other->id : 0), 0);
    }
    return rslt;
}

int
net_designer_change_side(Unit *unit, Side *side)
{
    int rslt = 0;

    if (my_rid == master_rid) {
	rslt = designer_change_side(unit, side);
    }
    if (numremotes > 0) {
	broadcast_command_5("designer-change-side", unit->id,
			    side_number(side), 0, 0, 0);
    }
    return rslt;
}

int
net_designer_disband(Unit *unit)
{
    int rslt = 0;

    if (my_rid == master_rid) {
	rslt = designer_disband(unit);
    }
    if (numremotes > 0) {
	broadcast_command_5("designer-disband", unit->id, 0, 0, 0, 0);
    }
    return rslt;
}

#endif /* DESIGNERS */

Feature *
net_create_feature(const char *feattype, char *name)
{
    Feature *rslt = NULL;

    if (my_rid == master_rid) {
	rslt = create_feature(feattype, name);
    }
    if (numremotes > 0) {
	run_error("net");
    }
    return rslt;
}

void
net_set_feature_type_name(Feature *feature, char *feattype)
{
    if (my_rid == master_rid) {
	set_feature_type_name(feature, feattype);
    }
    if (numremotes > 0) {
	run_error("net");
    }
}

void
net_set_feature_name(Feature *feature, char *name)
{
    if (my_rid == master_rid) {
	set_feature_name(feature, name);
    }
    if (numremotes > 0) {
	run_error("net");
    }
}

void
net_destroy_feature(Feature *feature)
{
    if (my_rid == master_rid) {
	destroy_feature(feature);
    }
    if (numremotes > 0) {
	run_error("net");
    }
}

void
net_renumber_features(void)
{
    if (my_rid == master_rid) {
	renumber_features();
    }
    if (numremotes > 0) {
	run_error("net");
    }
}

void
net_toggle_user_at(int u, int x, int y)
{
    if (my_rid == master_rid) {
    	toggle_user_at(find_unit(u), x, y);
    }
    if (numremotes > 0) {
	snprintf(spbuf, BUFSIZE, "Wuser %d %d %d %d %d %d %d",
		 0, x, y, u, 0, 0, 0);
	broadcast_packet(spbuf);
    }
}

static void
broadcast_unit_property(Side *side, Unit *unit, const char *prop, int val)
{
    char buf[BUFSIZE];

    if (unit == NULL || prop == NULL)
      return;
    snprintf(buf, sizeof(buf), "U%d %d %s %d",
	     (side ? side_number(side) : -1), unit->id, prop, val);
    broadcast_packet(buf);
}

static void
broadcast_unit_property_2(Side *side, Unit *unit, const char *prop, int val, int val2)
{
    char buf[BUFSIZE];

    if (unit == NULL || prop == NULL)
      return;
    snprintf(buf, sizeof(buf), "U%d %d %s %d %d",
	     (side ? side_number(side) : -1), unit->id, prop, val, val2);
    broadcast_packet(buf);
}

static void
broadcast_unit_property_5(Side *side, Unit *unit, const char *prop,
			  int val, int val2, int val3, int val4, int val5)
{
    char buf[BUFSIZE];

    if (unit == NULL || prop == NULL)
      return;
    snprintf(buf, sizeof(buf), "U%d %d %s %d %d %d %d %d",
	     (side ? side_number(side) : -1), unit->id, prop,
	     val, val2, val3, val4, val5);
    broadcast_packet(buf);
}

static void
broadcast_unit_property_6(Side *side, Unit *unit, const char *prop,
			  int val, int val2, int val3, int val4, int val5,
			  int val6)
{
    char buf[BUFSIZE];

    if (unit == NULL || prop == NULL)
      return;
    snprintf(buf, sizeof(buf), "U%d %d %s %d %d %d %d %d %d",
	     (side ? side_number(side) : -1), unit->id, prop,
	     val, val2, val3, val4, val5, val6);
    broadcast_packet(buf);
}

static void
broadcast_unit_str_property(Side *side, Unit *unit, const char *prop, const char *val)
{
    char buf[BUFSIZE];

    if (unit == NULL || prop == NULL)
      return;
    snprintf(buf, sizeof(buf), "U%d %d %s %s",
	     (side ? side_number(side) : -1), unit->id, prop,
	     (val ? val : ""));
    broadcast_packet(buf);
}

/* Action networking. */

static void
broadcast_action(Unit *unit, int actee, ActionType atype,
		 int arg0, int arg1, int arg2, int arg3)
{
    int n;
    const char *argtypes;
    char buf[BUFSIZE];

    if (unit == NULL)
      return;
    if ((int) atype < 0 || (int) atype >= NUMACTIONTYPES) {
	notify_all("internal error: invalid action type %d", (int) atype);
	return;
    }
    argtypes = actiondefns[(int) atype].argtypes;
    if (argtypes == NULL)
      argtypes = "";
    n = strlen(argtypes);
    if (n > MAXACTIONARGS) {
	notify_all("internal error: %d args to action", n);
	n = MAXACTIONARGS;
    }
    snprintf(buf, sizeof(buf), "A%d", unit->id);
    if (unit->id != actee) {
	tp_appendf(buf, sizeof(buf), "/%d", actee);
    }
    tp_appendf(buf, sizeof(buf), " %d", (int) atype);
    if (n > 0)
      tp_appendf(buf, sizeof(buf), " %d", arg0);
    if (n > 1)
      tp_appendf(buf, sizeof(buf), " %d", arg1);
    if (n > 2)
      tp_appendf(buf, sizeof(buf), " %d", arg2);
    if (n > 3)
      tp_appendf(buf, sizeof(buf), " %d", arg3);
    broadcast_packet(buf);
}

/* From actions.c. */

int
net_prep_none_action(Unit *unit, Unit *unit2)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_none_action(unit, unit2);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_NONE, 0, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_produce_action(Unit *unit, Unit *unit2, int m, int n)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_produce_action(unit, unit2, m, n);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_PRODUCE, m, n, 0, 0);
    }
    return rslt;
}

int
net_prep_extract_action(Unit *unit, Unit *unit2, int x, int y, int m, int n)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_extract_action(unit, unit2, x, y, m, n);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_EXTRACT, x, y, m, n);
    }
    return rslt;
}

int
net_prep_develop_action(Unit *unit, Unit *unit2, int u3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_develop_action(unit, unit2, u3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_DEVELOP, u3, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_toolup_action(Unit *unit, Unit *unit2, int u3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_toolup_action(unit, unit2, u3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_TOOL_UP, u3, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_create_in_action(Unit *unit, Unit *unit2, int u3, Unit *dest)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_create_in_action(unit, unit2, u3, dest);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_CREATE_IN,
			 u3, dest->id, 0, 0);
    }
    return rslt;
}

int
net_prep_create_at_action(Unit *unit, Unit *unit2, int u3, int x, int y, int z)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_create_at_action(unit, unit2, u3, x, y, z);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_CREATE_AT, u3, x, y, z);
    }
    return rslt;
}

int
net_prep_build_action(Unit *unit, Unit *unit2, Unit *newunit)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_build_action(unit, unit2, newunit);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_BUILD, newunit->id, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_repair_action(Unit *unit, Unit *unit2, Unit *unit3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_repair_action(unit, unit2, unit3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_REPAIR, unit3->id, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_disband_action(Unit *unit, Unit *unit2)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_disband_action(unit, unit2);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_DISBAND, 0, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_change_type_action(Unit *unit, Unit *unit2, int u3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_change_type_action(unit, unit2, u3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_CHANGE_TYPE, u3, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_change_side_action(Unit *unit, Unit *unit2, Side *side)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_change_side_action(unit, unit2, side);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_CHANGE_SIDE,
			 side_number(side), 0, 0, 0);
    }
    return rslt;
}

int
net_prep_alter_cell_action(Unit *unit, Unit *unit2, int x, int y, int t)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_alter_cell_action(unit, unit2, x, y, t);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_ALTER_TERRAIN, x, y, t, 0);
    }
    return rslt;
}

int
net_prep_add_terrain_action(Unit *unit, Unit *unit2,
			    int x, int y, int dir, int t)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_add_terrain_action(unit, unit2, x, y, dir, t);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_ADD_TERRAIN, x, y, dir, t);
    }
    return rslt;
}

int
net_prep_remove_terrain_action(Unit *unit, Unit *unit2,
			       int x, int y, int dir, int t)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_remove_terrain_action(unit, unit2, x, y, dir, t);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_REMOVE_TERRAIN,
			 x, y, dir, t);
    }
    return rslt;
}

/* From combat.c. */

int
net_prep_attack_action(Unit *unit, Unit *unit2, Unit *defender, int n)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_attack_action(unit, unit2, defender, n);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_ATTACK,
			 defender->id, n, 0, 0);
    }
    return rslt;
}

int
net_prep_overrun_action(Unit *unit, Unit *unit2, int x, int y, int z, int n)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_overrun_action(unit, unit2, x, y, z, n);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_OVERRUN, x, y, z, n);
    }
    return rslt;
}

int
net_prep_fire_at_action(Unit *unit, Unit *unit2, Unit *unit3, int m)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_fire_at_action(unit, unit2, unit3, m);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_FIRE_AT, unit3->id, m, 0, 0);
    }
    return rslt;
}

int
net_prep_fire_into_action(Unit *unit, Unit *unit2, int x, int y, int z, int m)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_fire_into_action(unit, unit2, x, y, z, m);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_FIRE_INTO, x, y, z, m);
    }
    return rslt;
}

int
net_prep_capture_action(Unit *unit, Unit *unit2, Unit *unit3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_capture_action(unit, unit2, unit3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_CAPTURE,
			 unit3->id, 0, 0, 0);
    }
    return rslt;
}

int
net_prep_detonate_action(Unit *unit, Unit *unit2, int x, int y, int z)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_detonate_action(unit, unit2, x, y, z);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_DETONATE, x, y, z, 0);
    }
    return rslt;
}

/* From move.c. */

int
net_prep_move_action(Unit *unit, Unit *unit2, int x, int y, int z)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_move_action(unit, unit2, x, y, z);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_MOVE, x, y, z, 0);
    }
    return rslt;
}

int
net_prep_enter_action(Unit *unit, Unit *unit2, Unit *unit3)
{
    int rslt;

    /* Check the prep action result first and return if it would fail. */
    if (unit == NULL || unit->act == NULL || unit2 == NULL) {
	return FALSE;
    }
    /* Then check the busy flag. */
    if (unit->busy) {
    	return TRUE;
    } else {
    	unit->busy = TRUE;
    }
    if (my_rid == master_rid) {
	rslt = prep_enter_action(unit, unit2, unit3);
    }
    if (numremotes > 0) {
	broadcast_action(unit, unit2->id, ACTION_ENTER, unit3->id, 0, 0, 0);
    }
    return rslt;
}

/* Task networking. */

static Task *tmptask;

/* (should remove, never used) */
void
net_add_task(Unit *unit, int pos, Task *task)
{
    if (my_rid == master_rid) {
	add_task(unit, pos, task);
    }
    if (numremotes > 0) {
	broadcast_add_task(unit, pos, task);
    }
}

void
net_set_capture_task(Unit *unit, int id, int capmethod, int n)
{
    if (my_rid == master_rid) {
	set_capture_task(unit, id, capmethod, n);
    }
    if (numremotes > 0) {
	tmptask = create_capture_task(unit, id, capmethod, n);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_set_occupy_task(Unit *unit, Unit *transport)
{
    if (my_rid == master_rid) {
	set_occupy_task(unit, transport);
    }
    if (numremotes > 0) {
	tmptask = create_occupy_task(unit, transport);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_set_collect_task(Unit *unit, int m, int x, int y)
{
    if (my_rid == master_rid) {
	set_collect_task(unit, m, x, y);
    }
    if (numremotes > 0) {
	tmptask = create_collect_task(unit, m, x, y);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_set_move_to_task(Unit *unit, int x, int y, int dist)
{
    if (my_rid == master_rid) {
	set_move_to_task(unit, x, y, dist);
    }
    if (numremotes > 0) {
	tmptask = create_move_to_task(unit, x, y, dist);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_move_to_task(Unit *unit, int x, int y, int dist)
{
    if (my_rid == master_rid) {
	push_move_to_task(unit, x, y, dist);
    }
    if (numremotes > 0) {
	tmptask = create_move_to_task(unit, x, y, dist);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_set_move_dir_task(Unit *unit, int dir, int n)
{
    if (my_rid == master_rid) {
	set_move_dir_task(unit, dir, n);
    }
    if (numremotes > 0) {
	tmptask = create_move_dir_task(unit, dir, n);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_move_dir_task(Unit *unit, int dir, int n)
{
    if (my_rid == master_rid) {
	push_move_dir_task(unit, dir, n);
    }
    if (numremotes > 0) {
	tmptask = create_move_dir_task(unit, dir, n);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

/* Construct Task */

void
net_set_construct_task(Unit *unit, int u, int run, int transid, int x, int y)
{
    if (my_rid == master_rid) {
	set_construct_task(unit, u, run, transid, x, y);
    }
    if (numremotes > 0) {
	tmptask = create_construct_task(unit, u, run, transid, x, y);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_construct_task(Unit *unit, int u, int run, int transid, int x, int y)
{
    if (my_rid == master_rid) {
	push_construct_task(unit, u, run, transid, x, y);
    }
    if (numremotes > 0) {
	tmptask = create_construct_task(unit, u, run, transid, x, y);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

/* Build Task */

void
net_set_build_task(Unit *unit, int id, int cp)
{
    if (my_rid == master_rid) {
	set_build_task(unit, id, cp);
    }
    if (numremotes > 0) {
	tmptask = create_build_task(unit, id, cp);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_build_task(Unit *unit, int id, int cp)
{
    if (my_rid == master_rid) {
	push_build_task(unit, id, cp);
    }
    if (numremotes > 0) {
	tmptask = create_build_task(unit, id, cp);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

/* Repair Task */

void
net_set_repair_task(Unit *unit, int id, int hp)
{
    if (my_rid == master_rid) {
	set_repair_task(unit, id, hp);
    }
    if (numremotes > 0) {
	tmptask = create_repair_task(unit, id, hp);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_repair_task(Unit *unit, int id, int hp)
{
    if (my_rid == master_rid) {
	push_repair_task(unit, id, hp);
    }
    if (numremotes > 0) {
	tmptask = create_repair_task(unit, id, hp);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_set_develop_task(Unit *unit, int u2, int techgoal)
{
    if (my_rid == master_rid) {
	set_develop_task(unit, u2, techgoal);
    }
    if (numremotes > 0) {
	tmptask = create_develop_task(unit, u2, techgoal);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_develop_task(Unit *unit, int u2, int n)
{
    if (my_rid == master_rid) {
	push_develop_task(unit, u2, n);
    }
    if (numremotes > 0) {
	tmptask = create_develop_task(unit, u2, n);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_push_hit_unit_task(Unit *unit, int id, int hitmethod, int n)
{
    if (my_rid == master_rid) {
	push_hit_unit_task(unit, id, hitmethod, n);
    }
    if (numremotes > 0) {
	tmptask = create_hit_unit_task(unit, id, hitmethod, n);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_set_hit_unit_task(Unit *unit, int id, int hitmethod, int n)
{
    if (my_rid == master_rid) {
	set_hit_unit_task(unit, id, hitmethod, n);
    }
    if (numremotes > 0) {
	tmptask = create_hit_unit_task(unit, id, hitmethod, n);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_set_disband_task(Unit *unit)
{
    if (my_rid == master_rid) {
	set_disband_task(unit);
    }
    if (numremotes > 0) {
	tmptask = create_task(TASK_DISBAND);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_set_resupply_task(Unit *unit, int m)
{
    if (my_rid == master_rid) {
	set_resupply_task(unit, m);
    }
    if (numremotes > 0) {
	tmptask = create_resupply_task(unit, m);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_occupy_task(Unit *unit, Unit *transport)
{
    if (my_rid == master_rid) {
	push_occupy_task(unit, transport);
    }
    if (numremotes > 0) {
	tmptask = create_occupy_task(unit, transport);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_push_pickup_task(Unit *unit, Unit *occ)
{
    if (my_rid == master_rid) {
	push_pickup_task(unit, occ);
    }
    if (numremotes > 0) {
	tmptask = create_pickup_task(unit, occ);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_push_produce_task(Unit *unit, int m, int n)
{
    if (my_rid == master_rid) {
	push_produce_task(unit, m, n);
    }
    if (numremotes > 0) {
	tmptask = create_produce_task(unit, m, n);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

void
net_set_sentry_task(Unit *unit, int n)
{
    if (my_rid == master_rid) {
	set_sentry_task(unit, n);
    }
    if (numremotes > 0) {
	tmptask = create_sentry_task(unit, n);
	broadcast_add_task(unit, CLEAR_AGENDA, tmptask);
	free_task(tmptask);
    }
}

void
net_push_sentry_task(Unit *unit, int n)
{
    if (my_rid == master_rid) {
	push_sentry_task(unit, n);
    }
    if (numremotes > 0) {
	tmptask = create_sentry_task(unit, n);
	broadcast_add_task(unit, 0, tmptask);
	free_task(tmptask);
    }
}

static void
broadcast_add_task(Unit *unit, int pos, Task *task)
{
    int numargs, i;
    char buf[BUFSIZE];
    const char *argtypes;

    if (unit == NULL || task == NULL)
      return;
    if ((int) task->type < 0 || (int) task->type >= NUMTASKTYPES) {
	notify_all("internal error: invalid task type %d", (int) task->type);
	return;
    }
    argtypes = taskdefns[task->type].argtypes;
    if (argtypes == NULL)
      argtypes = "";
    numargs = strlen(argtypes);
    if (numargs > MAXTASKARGS) {
	notify_all("internal error: %d args to task", numargs);
	numargs = MAXTASKARGS;
    }
    snprintf(buf, sizeof(buf), "T%d %d %d %d %d",
	    unit->id, pos, (int) task->type, task->execnum, task->retrynum);
    for (i = 0; i < numargs; ++i)
      tp_appendf(buf, sizeof(buf), " %d", task->args[i]);
    broadcast_packet(buf);
}

/* World tweaking. */

#ifdef DESIGNERS

void
net_paint_cell(Side *side, int x, int y, int r, int t)
{
    if (my_rid == master_rid) {
	paint_cell(side, x, y, r, t);
    }
    if (numremotes > 0) {
	broadcast_layer_change("cell", side, x, y, r, t, 0, 0);
    }
}

void
net_paint_border(Side *side, int x, int y, int dir, int t, int mode)
{
    if (my_rid == master_rid) {
	paint_border(side, x, y, dir, t, mode);
    }
    if (numremotes > 0) {
	broadcast_layer_change("bord", side, x, y, dir, t, mode, 0);
    }
}

void
net_paint_connection(Side *side, int x, int y, int dir, int t, int mode)
{
    if (my_rid == master_rid) {
	paint_connection(side, x, y, dir, t, mode);
    }
    if (numremotes > 0) {
	broadcast_layer_change("conn", side, x, y, dir, t, mode, 0);
    }
}

void
net_paint_coating(Side *side, int x, int y, int r, int t, int depth)
{
    if (my_rid == master_rid) {
	paint_coating(side, x, y, r, t, depth);
    }
    if (numremotes > 0) {
	broadcast_layer_change("coat", side, x, y, r, t, depth, 0);
    }
}

void
net_paint_people(Side *side, int x, int y, int r, int s)
{
    if (my_rid == master_rid) {
	paint_people(side, x, y, r, s);
    }
    if (numremotes > 0) {
	broadcast_layer_change("peop", side, x, y, r, s, 0, 0);
    }
}

void
net_paint_control(Side *side, int x, int y, int r, int s)
{
    if (my_rid == master_rid) {
	paint_control(side, x, y, r, s);
    }
    if (numremotes > 0) {
	broadcast_layer_change("ctrl", side, x, y, r, s, 0, 0);
    }
}

void
net_paint_feature(Side *side, int x, int y, int r, int f)
{
    if (my_rid == master_rid) {
	paint_feature(side, x, y, r, f);
    }
    if (numremotes > 0) {
	broadcast_layer_change("feat", side, x, y, r, f, 0, 0);
    }
}

void
net_paint_elevation(Side *side, int x, int y, int r, int code, int elev,
		    int vary)
{
    if (my_rid == master_rid) {
	paint_elevation(side, x, y, r, code, elev, vary);
    }
    if (numremotes > 0) {
	broadcast_layer_change("elev", side, x, y, r, code, elev, vary);
    }
}

void
net_paint_temperature(Side *side, int x, int y, int r, int temp)
{
    if (my_rid == master_rid) {
	paint_temperature(side, x, y, r, temp);
    }
    if (numremotes > 0) {
	broadcast_layer_change("temp", side, x, y, r, temp, 0, 0);
    }
}

void
net_paint_material(Side *side, int x, int y, int r, int m, int amt)
{
    if (my_rid == master_rid) {
	paint_material(side, x, y, r, m, amt);
    }
    if (numremotes > 0) {
	broadcast_layer_change("m", side, x, y, r, m, amt, 0);
    }
}

void
net_paint_clouds(Side *side, int x, int y, int r, int cloudtype, int bot,
		 int hgt)
{
    if (my_rid == master_rid) {
	paint_clouds(side, x, y, r, cloudtype, bot, hgt);
    }
    if (numremotes > 0) {
	broadcast_layer_change("clouds", side, x, y, r, cloudtype, 0, 0);
	broadcast_layer_change("cloud-bottoms", side, x, y, r, bot, 0, 0);
	broadcast_layer_change("cloud-heights", side, x, y, r, hgt, 0, 0);
    }
}

void
net_paint_winds(Side *side, int x, int y, int r, int dir, int force)
{
    if (my_rid == master_rid) {
	paint_winds(side, x, y, r, dir, force);
    }
    if (numremotes > 0) {
	broadcast_layer_change("wind", side, x, y, r, dir, force, 0);
    }
}

static void
broadcast_layer_change(const char *layername, Side *side, int x, int y,
		       int a1, int a2, int a3, int a4)
{
    char buf[BUFSIZE];

    if (layername == NULL || side == NULL)
      return;
    snprintf(buf, sizeof(buf), "W%s %d %d %d %d %d %d %d",
	    layername, side->id, x, y, a1, a2, a3, a4);
    broadcast_packet(buf);
}

#endif /* DESIGNERS */

void
send_quit(void)
{
    /* (should have more error-handling, since may be called in bad
       situations) */
    snprintf(spbuf, BUFSIZE, "Q%d", my_rid);
    broadcast_packet(spbuf);
    flush_outgoing_queue();
}

/* Given a buffer with a packet in it, send it all the places that
   it should go. */

static void
broadcast_packet(char *buf)
{
    int rid;
    extern int in_run_game;
 
    if (in_run_game) {
	notify_all("Attempting to send \"%s\" while in run_game", buf);
    }
    if (my_rid == master_rid) {
	for_all_remotes(rid) {
	    if (rid != my_rid) {
		send_packet(rid, buf);
	    }
	}
    } else {
	/* Send to master; master will echo back eventually. */
	send_packet(master_rid, buf);
    }
}

/* Given a packet to be sent, package it up (add header, embed escape
   chars, add checksum), send, and maybe wait for acknowledgement. */

int
send_packet(int id, const char *inbuf)
{
    int i, j, csum, numtimeouts;
    char buf[BUFSIZE];

    if (inbuf == NULL)
      inbuf = (char *) "";
    if (my_rid != master_rid && !sendnow) {
	/* Add packet to the outgoing queue. */
	save_outgoing_packet(id, inbuf);
	Dprintf("OutQ: %d \"%s\"\n", id, inbuf);
	return TRUE;
    }
    Dprintf("Send: %d \"%s\"\n", id, inbuf);
    j = 0;
    csum = 0;
    buf[j++] = STARTPKT;
    /* Copy the input buffer into the packet, changing any special
       characters into escape sequences along the way.  Leave room for
       the end marker, two checksum digits, and the terminating NUL. */
    for (i = 0; inbuf[i] != '\0'; ++i) {
	int need = (inbuf[i] == STARTPKT || inbuf[i] == ENDPKT
		    || inbuf[i] == ESCAPEPKT) ? 2 : 1;
	if (j + need > (int) sizeof(buf) - 4)
	  break;
	if (inbuf[i] == STARTPKT) {
	    buf[j++] = ESCAPEPKT;
	    buf[j++] = STARTPKTESC;
	} else if (inbuf[i] == ENDPKT) {
	    buf[j++] = ESCAPEPKT;
	    buf[j++] = ENDPKTESC;
	} else if (inbuf[i] == ESCAPEPKT) {
	    buf[j++] = ESCAPEPKT;
	    buf[j++] = ESCAPEPKTESC;
	} else {
	    buf[j++] = inbuf[i];
	}
	csum += (unsigned char) inbuf[i];
    }
    buf[j++] = ENDPKT;
    /* Add on the checksum, in hex. */
    buf[j++] = tohex ((csum >> 4) & 0xf);
    buf[j++] = tohex (csum & 0xf);
    buf[j++] = '\0';
    if (display_traffic)
      notify_all("To %d: %s", id, inbuf);
    low_send(id, buf);
    /* Wait for the packet's receipt to be acknowledged. */
    numtimeouts = 0;
    expecting_ack = TRUE;
    while (expecting_ack) {
    	time_t start_time, now;
	
    	time(&start_time);
	receive_data(30, MAXPACKETS);
	time(&now);
	if (!expecting_ack) {
	    if (display_traffic)
	      notify_all("From %d: ack after %d s", id, now - start_time);
	    break;
	}
	notify_all("Timed out waiting for ack");
	Dprintf("Timed out waiting for ack\n");
	++numtimeouts;
#if (1)
	if (hosting && my_rid == master_rid) {
	    /* If we're the master, we MUST be assured that our
	       packets have been received, since we've already changed
	       our own state and can't undo it. So we will loop here
	       for a long time, can only get out early if run_warning
	       includes a quit option. */
#endif
	    if (numtimeouts > 200)
	      run_error("Timed out %d times", numtimeouts);
#if (1)
	} else {
	    /* If we're not the master, then we haven't actually
	       changed our own state, and so we can continue on
	       safely.  The user will have to retry whatever state
	       change was desired. */
	    expecting_ack = FALSE;
	    return FALSE;
	}
#endif
    }
    return TRUE;
}

struct q_entry {
  int id;
  char *buf;
  struct q_entry *next;
} *outgoing, *outgoing_last, *incoming, *incoming_last;

static void
save_outgoing_packet(int id, const char *inbuf)
{
    struct q_entry *entry;

    if (inbuf == NULL)
      inbuf = (char *) "";
    entry = (struct q_entry *) xmalloc (sizeof (struct q_entry));
    entry->id = id;
    entry->buf = copy_string(inbuf);
    entry->next = NULL;
    if (outgoing_last) {
	outgoing_last->next = entry;
    } else {
	outgoing = entry;
    }
    outgoing_last = entry;
}

void
flush_outgoing_queue(void)
{
    struct q_entry *entry, *next;

    if (my_rid != master_rid) {
	sendnow = TRUE;
	for (entry = outgoing; entry != NULL; entry = next) {
	    next = entry->next;
	    send_packet(entry->id, entry->buf);
	    free(entry->buf);
	    free(entry);
	}
	outgoing = outgoing_last = NULL;
	sendnow = FALSE;
    }
}

static void
save_incoming_packet(int id, char *inbuf)
{
    struct q_entry *entry;

    if (inbuf == NULL)
      inbuf = (char *) "";
    entry = (struct q_entry *) xmalloc (sizeof (struct q_entry));
    entry->id = id;
    entry->buf = copy_string(inbuf);
    entry->next = NULL;
    if (incoming_last) {
	incoming_last->next = entry;
    } else {
	incoming = entry;
    }
    incoming_last = entry;
}

/* Flush up to lim number of packets. 
   Return the number of packets actually flushed. */

int
flush_incoming_queue(int lim)
{
    struct q_entry *entry;
    int	packets = 0;
    
    if (display_traffic)
	notify_all("Starting to flush the incoming queue.");
    Dprintf("Starting to flush the incoming queue.\n");
    flushing = TRUE;
    while (incoming != NULL && packets < lim) {
	entry = incoming;
	incoming = entry->next;
	if (incoming == NULL)
	  incoming_last = NULL;
	receive_packet(entry->id, entry->buf);
	free(entry->buf);
	free(entry);
	packets++;
    }
    if (display_traffic)
	notify_all("%d packets flushed from the incoming queue.", packets);
    Dprintf("%d packets flushed from the incoming queue.\n", packets);
    if (incoming == NULL) {
    	if (display_traffic)
	    notify_all("The incoming queue is empty.");
	Dprintf("The incoming queue is empty.\n");
	incoming = incoming_last = NULL;
    } else {
    	if (display_traffic)
	    notify_all("Packets still left in the incoming queue.");
	Dprintf("Packets still left in the incoming queue.\n");
    }
    flushing = FALSE;
    return packets;
}

static char *packetbuf;

static char *rsltbuf;

static int rsltid;

#define PACKETBUFSIZE 1000

static time_t nothing_start_time;

static int nothing_count;

static int nothing_timeout;

static void
remove_chars(char *buf, int n)
{
    size_t len;

    if (buf == NULL || n <= 0)
      return;
    len = strlen(buf);
    if ((size_t) n > len)
      n = (int) len;
    memmove(buf, buf + n, len - (size_t) n + 1);
}

/* Handle the basic process of receiving up to lim number of packets. */

void
receive_data(int timeout, int lim)
{
    char buf[2000], *pktend;
    int retry = 10, gotsome, i, j, len, csum, pktcsum, packets = 0;

    /* (should have buffers for each remote prog) */
    if (packetbuf == NULL) {
	packetbuf = (char *)xmalloc(PACKETBUFSIZE);
	packetbuf[0] = '\0';
    }
    if (rsltbuf == NULL) {
	rsltbuf = (char *)xmalloc(PACKETBUFSIZE + 1);
	rsltbuf[0] = '\0';
    }
    if (incoming != NULL && process_packets && !expecting_ack) {
	packets += flush_incoming_queue(lim - packets);
	return;
    }
    while (retry > 0 && packets < lim) {
	if (packetbuf[0] == STARTPKT) {
	    pktend = strchr(packetbuf, ENDPKT);
	    if (pktend != NULL
		&& strlen(packetbuf) >= (size_t) (pktend - packetbuf + 3)) {
		/* We have accumulated a whole packet. */
		len = pktend - packetbuf - 1;
		/* Copy out the packet's contents, handling escape
		   chars and computing checksum along the way. */
		j = 0;
		csum = 0;
		for (i = 1; i < len + 1; ++i) {
		    if (j >= PACKETBUFSIZE)
		      break;
		    if (packetbuf[i] == ESCAPEPKT
			&& packetbuf[i+1] == STARTPKTESC) {
			rsltbuf[j++] = STARTPKT;
			++i;
		    } else if (packetbuf[i] == ESCAPEPKT
			       && packetbuf[i+1] == ENDPKTESC) {
			rsltbuf[j++] = ENDPKT;
			++i;
		    } else if (packetbuf[i] == ESCAPEPKT
			       && packetbuf[i+1] == ESCAPEPKTESC) {
			rsltbuf[j++] = ESCAPEPKT;
			++i;
		    } else {
			rsltbuf[j++] = packetbuf[i];
		    }
		    csum += (unsigned char) rsltbuf[j-1];
		}
		rsltbuf[j++] = '\0';
		csum &= 0xff;
		/* Extract the checksum that was sent. */
		if (!isxdigit((unsigned char) packetbuf[len + 2])
		    || !isxdigit((unsigned char) packetbuf[len + 3])) {
		    run_warning("Invalid packet checksum digits");
		    remove_chars(packetbuf, len + 4);
		    goto look_for_data;
		}
		pktcsum = fromhex(packetbuf[len + 2]) << 4;
		pktcsum |= fromhex(packetbuf[len + 3]);
		/* Remove the packet from the buffer. */
		remove_chars(packetbuf, len + 4);
		if (csum != pktcsum && pktcsum != 0) {
		    run_warning("checksum error, received %x, calced %x",
				pktcsum, csum);
		    /* what to do with the packet? should require resend */
		}
		if (expecting_ack) {
		    Dprintf(
"Packet received while expecting ack, saving \"%s\"\n", rsltbuf);
		    save_incoming_packet(rsltid, rsltbuf);
		    /* (Should we ack an unexpected packet?) */
		    Dprintf("Sending ack to unexpected packet\n");
		    low_send(rsltid, "+");
#if (1)
		    /* Check if the unexpected packet was followed by the ack 
		       that we were looking for. This solved all the host 
		       timeout problems with the network code. */
		    if (packetbuf[0] == '+') {
		    	expecting_ack = FALSE;
			Dprintf("Trailing ack received\n");
			remove_chars(packetbuf, 1);
			/* Immediately flush the unexpected packet that was 
			   saved while we were waiting for the ack. 
			   The test for flushing is to avoid infinite 
			   recursion due to rebroadcasting by the master of
			   packets that are flushed. */
	    		if (process_packets && flushing == FALSE) {
			    packets += flush_incoming_queue(lim - packets);
			}
			/* Always returning here instead of going to
			  look_for_data solved the problem with
			  occasional 30 sec lockups of the host when
			  playing against a tcltk client. These cases
			  would always trigger the characteristic
			  debug message "Rcvd nothing 0 times (timeout
			  0 secs)" below. */
			return;
		    }
#endif
		    goto look_for_data;
		}
		if (rsltid == 0) {
		    run_warning("Packet from rid == 0, discarded \"%s\"",
				rsltbuf);
		    goto look_for_data;
		}
		Dprintf("Sending ack\n");
		if (display_traffic)
		  notify_all("From %d: %s", rsltid, rsltbuf);
		low_send(rsltid, "+");
		/* The interpretation process needs to be last, 
		   because it may in turn cause more packets to be sent. */
		if (process_packets /*&& flushing == FALSE*/ && packets < lim) {
		    receive_packet(rsltid, rsltbuf);
		/* We dont want to process the packet right now. */
		} else {
		    save_incoming_packet(rsltid, rsltbuf);
		}
		retry = 0;
	    } else {
		/* Part of a packet, but not the whole thing -
                   continue waiting. */
		--retry;
		goto look_for_data;
	    }
	/* One of our calls to 'send_packet' will be happy if we receive an 
	   ack, because it can then go ahead a finish up. */
	} else if (packetbuf[0] == '+') {
	    expecting_ack = FALSE;
	    Dprintf("Ack received\n");
	    remove_chars(packetbuf, 1);
	    /* Immediately flush any packets that accumulated while we were
	       waiting for the ack. The test for flushing is to prevent 
	       infinite recursion by the master due to rebroadcasting of 
	       packets that are flushed. */
	    if (incoming != NULL && process_packets && flushing == FALSE) {
		packets += flush_incoming_queue(lim - packets);
		return;
	    }
	    /* If packetbuf is empty we are done. */
	    if (packetbuf[0] == '\0') {
		retry = 0;
	    }
	} else if (strlen(packetbuf) > 0) {
	    Dprintf("Removing garbage char '%c' (0x%x)\n",
		    packetbuf[0], packetbuf[0]);
	    remove_chars(packetbuf, 1);
	} else {
	look_for_data:
	    gotsome = low_receive(&rsltid, buf, BUFSIZE, timeout);
	    /* Debugging printout. */
	    if (gotsome) {
		if (nothing_count > 0) {
		    Dprintf("Rcvd nothing %d times (timeout %d secs)\n",
			    nothing_count, nothing_timeout);
		    nothing_count = 0;
		}
		Dprintf("Rcvd: %d \"%s\"\n", rsltid, (buf[0] ? buf : "<null>"));
	    } else {
		time_t now;

		if (nothing_count == 0)
		  time(&nothing_start_time);
		time(&now);
		if (idifftime(now, nothing_start_time) > 0
		    || timeout != nothing_timeout) {
		    Dprintf("Rcvd nothing %d times (timeout %d secs)\n",
			    nothing_count, nothing_timeout);
		    nothing_count = 0;
		} else {
		    ++nothing_count;
		    nothing_timeout = timeout;
		}
		nothing_timeout = timeout;
	    }
	    if (gotsome) {
		size_t cur = strlen(packetbuf), add = strlen(buf);
		if (cur + add >= PACKETBUFSIZE) {
		    run_warning("packet buffer overflow");
		    packetbuf[0] = '\0';
		    return;
		}
		memcpy(packetbuf + cur, buf, add + 1);
		/* Go around and see if we have something now. */
		--retry;
	    } else {
		retry = 0;
	    }
	}
    }
}

/* Given a received packet, take it apart and do what it says. */

void
receive_packet(int id, char *buf)
{
    int should_rebroadcast;

    if (buf == NULL)
      return;
    Dprintf("From %d: \"%s\"\n", id, buf);
    if (downloading) {
	if (strcmp(buf, "\neludoMemag\n") == 0) {
	    Module *oldmodule = mainmodule;
	    Module *dlmod;

	    /* We've seen the end-of-module marker, now interpret. */
	    downloading = FALSE;
	    if (downloadbuf == NULL) {
		init_error("No download buffer available");
		return;
	    }
	    dlmod = get_game_module("*download*");
	    if (dlmod == NULL) {
		free(downloadbuf);
		downloadbuf = NULL;
		return;
	    }
	    dlmod->contents = downloadbuf;
	    /* The sequence below is similar to that in load_game_module. */
	    if (!open_module(dlmod, FALSE)) {
		dlmod->contents = NULL;
		free(downloadbuf);
		downloadbuf = NULL;
		mainmodule = oldmodule;
		return;
	    }
	    mainmodule = dlmod;
	    downloadbuf = NULL; /* now owned by the module */
	    read_forms(dlmod);
	    close_module(dlmod);
	    dlmod->loaded = TRUE;
	    if (g_turn() > 0)
	      midturnrestore = TRUE;
	    if (g_random_state() >= 0)
	      init_xrandom(g_random_state());
	    check_game_validity();
	    start_variant_setup_stage();
	} else {
	    size_t cur, add;
	    if (downloadbuf == NULL) {
		downloadbuf = (char *)xmalloc(200000);
		downloadbuf[0] = '\0';
	    }
	    cur = strlen(downloadbuf);
	    add = strlen(buf);
	    /* Make sure we have space with which to concatenate. */
	    if (cur + add >= 200000) {
		init_error("Exceeded download buffer size");
		return;
	    }
	    memcpy(downloadbuf + cur, buf, add + 1);
	}
    } else {
	should_rebroadcast = TRUE;
	switch (buf[0]) {
	  case 'A':
	    receive_action(buf + 1);
	    break;
	  case 'B':
	    if (buf[1] != '\0') {
		run_warning("Malformed B packet, ignoring");
		should_rebroadcast = FALSE;
		break;
	    }
	    receive_bugoff(id);
	    break;
	  case 'D':
	    receive_view(buf + 1);
	    break;
	  case 'C':
	    receive_command(buf + 1);
	    break;
	  case 'E':
	    receive_error(id, buf + 1);
	    should_rebroadcast = FALSE;
	    break;
	  case 'M':
	    receive_net_message(buf + 1);
	    break;
	  case 'P':
	    receive_player_prop(buf + 1);
	    break;
	  case 'Q':
	    receive_quit(buf + 1);
	    break;
	  case 'R': {
	    long rs = 0;
	    const char *p = buf + 1;
	    if (tp_parse_bound_long(&p, &rs) && tp_valid_randstate(rs)) {
		new_randstate = rs;
		if (new_randstate != randstate) {
		    Dprintf("Rand state change: %ld -> %ld\n",
			    randstate, new_randstate);
		} else {
		    Dprintf("Rand state matches\n");
		}
		randstate = new_randstate;
	    } else {
		run_warning("Malformed randstate packet \"%s\"", buf + 1);
	    }
	    /* This is only issued by the master, no need to rebroadcast. */
	    should_rebroadcast = FALSE;
	    break;
	  }
	  case 'S':
	    receive_side_prop(buf + 1);
	    break;
	  case 'T':
	    receive_task(buf + 1);
	    break;
	  case 'U':
	    receive_unit_prop(buf + 1);
	    break;
	  case 'V':
	    if (!tp_valid_text(buf + 1, FALSE)) {
		run_warning("Malformed version packet, ignoring");
	    } else if (strcmp(buf + 1, version_string()) != 0) {
		init_warning(
"Xconq versions \"%s\" and \"%s\" should not link up",
			     buf + 1, version_string());
	    }
	    should_rebroadcast = FALSE;
	    break;
	  case 'W':
	    receive_world_prop(buf + 1);
	    break;
	  case 'X':
	    receive_run_game(buf + 1);
	    /* This is only issued by the master, no need to rebroadcast. */
	    should_rebroadcast = FALSE;
	    break;
	  case 'Z':
	    receive_game_checksum(buf + 1);
	    /* Checksums may be broadcast, but not automatically. */
	    should_rebroadcast = FALSE;
	    break;
	  case 'a':
	    if (strcmp(buf + 1, "START") == 0) {
		start_player_setup_stage();
		/* This is only issued by the master, no need to
                   rebroadcast. */
		should_rebroadcast = FALSE;
	    } else if (strcmp(buf + 1, "OK") == 0) {
		start_game_ready_stage();
		/* This is only issued by the master, no need to
                   rebroadcast. */
		should_rebroadcast = FALSE;
	    } else {
		receive_assignment_setting(buf + 1);
	    }
	    break;
	  case 'c':
	    receive_chat(buf + 1);
	    break;
	  case 'f':
	  /* We received the filename of a saved game. */
	    if (buf[1] == ' ') {
		const char *fname = buf + 2;
		if (!xconq_valid_path(fname) || fname[0] == '\0') {
		    run_warning("Invalid saved game filename \"%s\"", fname);
		    should_rebroadcast = FALSE;
		    break;
		}
		Module *module = create_game_module(NULL);
		if (module != NULL) {
		    Module *oldmodule = mainmodule;
		    module->filename = copy_string(fname);
		    mainmodule = module;
		    load_game_module(module, TRUE);
		    if (module->loaded) {
			check_game_validity();
		    } else {
			mainmodule = oldmodule;
			run_warning("Could not load saved game \"%s\"", fname);
		    }
		}
	    } else {
		downloading = TRUE;
		/* (should use obstack here) */
		if (downloadbuf == NULL)
		  downloadbuf = (char *)xmalloc(200000);
		downloadbuf[0] = '\0';
	    }
	    should_rebroadcast = FALSE;
	    break;
	  case 'g':
	  /* We received the name of a library module. */
	    if (buf[1] == ' ') {
		const char *mname = buf + 2;
		if (!xconq_valid_relpath(mname) || mname[0] == '\0') {
		    run_warning("Invalid module name \"%s\"", mname);
		    should_rebroadcast = FALSE;
		    break;
		}
		Module *module = get_game_module(mname);
		if (module != NULL) {
		    Module *oldmodule = mainmodule;
		    mainmodule = module;
		    load_game_module(module, TRUE);
		    if (module->loaded) {
			check_game_validity();
		    } else {
			mainmodule = oldmodule;
			run_warning("Could not load module \"%s\"", mname);
		    }
		}
	    } else {
		downloading = TRUE;
		/* (should use obstack here) */
		if (downloadbuf == NULL)
		  downloadbuf = (char *)xmalloc(200000);
		downloadbuf[0] = '\0';
	    }
	    should_rebroadcast = FALSE;
	    break;
	  case 'j':
	    /* Only let people join if the game has not yet started. */
	    if (current_stage == initial_stage
		&& id >= 1 && id <= MAXSIDES) {
		const char *spec = buf + 1;
		if (!tp_valid_text(spec, FALSE)
		    || strlen(spec) > BUFSIZE - 8) {
		    run_warning("Invalid join spec in j packet, ignoring");
		    should_rebroadcast = FALSE;
		    break;
		}
		send_remote_id(id);
		add_remote_program(id, buf + 1);
	    } else {
	    	    send_bugoff(id);
	    }
	    /* Don't rebroadcast, the master will handle specially. */
	    should_rebroadcast = FALSE;
	    break;
	  case 'p':
	    receive_remote_program(buf + 1);
	    /* This is only issued by the master, no need to rebroadcast. */
	    should_rebroadcast = FALSE;
	    break;
	  case 'r': {
	    int rid = 0;
	    const char *p = buf + 1;
	    if (tp_parse_bound_ints(&p, &rid, 1)
		&& rid >= 1 && rid <= MAXSIDES) {
		my_rid = rid;
	    } else {
		run_warning("Malformed remote id packet \"%s\"", buf + 1);
	    }
	    /* This is only issued by the master, no need to rebroadcast. */
	    should_rebroadcast = FALSE;
	    break;
	  }
	  case 's':
	    if (buf[1] == '\0')
	      start_game_load_stage();
	    else
	      run_warning("Malformed s packet, ignoring");
	    /* This is only issued by the master, no need to rebroadcast. */
	    should_rebroadcast = FALSE;
	    break; 
	  case 'v':
	    if (strcmp(buf + 1, "START") == 0) {
		start_variant_setup_stage();
		/* This is only issued by the master, no need to
                   rebroadcast. */
		should_rebroadcast = FALSE;
	    } else if (strcmp(buf + 1, "OK") == 0) {
		start_player_pre_setup_stage();
		/* This is only issued by the master, no need to
                   rebroadcast. */
		should_rebroadcast = FALSE;
	    } else {
		receive_variant_setting(buf + 1);
	    }
	    break;
	  case 'w':
	    if (xconq_valid_relpath(buf + 1)) {
		save_game(buf + 1);
		/* This can be issued by any player. */
		should_rebroadcast = TRUE;
	    } else {
		run_warning("Invalid save filename \"%s\"", buf + 1);
		should_rebroadcast = FALSE;
	    }
	    break;
	  default:
	    /* Since the protocol's purpose is to keep multiple
	       executables' state in sync, every kind of packet must
	       be understood. */
	    run_warning("Packet not recognized: \"%s\"\n", buf);
	    break;
	}
	/* The master should rebroadcast most types of packets
	   automatically, so all programs stay in sync. */
	if (my_rid != 0 && my_rid == master_rid && should_rebroadcast)
	  broadcast_packet(buf);
    }
}

static void
receive_net_message(char *str)
{
    int id = 0, sidemask = 0;
    const char *p = (str != NULL ? str : "");
    const char *text;
    Side *side;

    if (!tp_scan_int(&p, &id)) {
	run_warning("Malformed M packet \"%s\", ignoring", p ? p : "");
	return;
    }
    side = side_n(id);
    if (side == NULL) {
	run_warning("Unknown side in M packet \"%s\", ignoring", str ? str : "");
	return;
    }
    if (!tp_require_space(&p) || !tp_scan_int(&p, &sidemask)) {
	run_warning("Malformed M packet \"%s\", ignoring", str ? str : "");
	return;
    }
    if (!(sidemask == ALLSIDES
	  || (sidemask >= 0 && sidemask <= ((1 << (MAXSIDES + 1)) - 1)))) {
	run_warning("Invalid side mask in M packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    if (!tp_take_space(&p)) {
	run_warning("Malformed M packet \"%s\", ignoring", str ? str : "");
	return;
    }
    text = p;
    if (!tp_valid_chat_text(text, FALSE)) {
	run_warning("Invalid text in M packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    /* Note that this is the internal form of "send", which just copies
       to all local recipients. */
    send_message(side, (SideMask) sidemask, text);
}

static void
receive_command(char *str)
{
    int args[5] = {0, 0, 0, 0, 0};
    Side *side;
    Unit *unit, *unit2;
    const char *p;

    if (str == NULL)
      return;
    if (strncmp(str, "wake-unit ", sizeof("wake-unit ") - 1) == 0) {
	p = str + sizeof("wake-unit ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	if (args[3] != 0 || args[4] != 0 || !tp_valid_flag(args[2]))
	  goto badcmd;
	side = side_n(args[0]);
	if (side == NULL)
	  goto badcmd;
	unit = find_unit(args[1]);
	if (unit == NULL)
	  goto badcmd;
	wake_unit(side, unit, args[2]);
    } else if (strncmp(str, "wake-area ", sizeof("wake-area ") - 1) == 0) {
	p = str + sizeof("wake-area ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	if (!tp_valid_flag(args[4]) || !tp_valid_radius(args[3]))
	  goto badcmd;
	side = side_n(args[0]);
	if (side == NULL || !in_area(args[1], args[2]))
	  goto badcmd;
	wake_area(side, args[1], args[2], args[3], args[4]);
    } else if (strncmp(str, "designer-create-unit ",
		      sizeof("designer-create-unit ") - 1) == 0) {
	p = str + sizeof("designer-create-unit ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	side = side_n(args[0]);
	if (side == NULL
	    || !is_unit_type(args[1])
	    || (args[2] != 0 && side_n(args[2]) == NULL)
	    || !in_area(args[3], args[4]))
	  goto badcmd;
	designer_create_unit(side, args[1], args[2], args[3], args[4]);
    } else if (strncmp(str, "designer-teleport ",
		      sizeof("designer-teleport ") - 1) == 0) {
	p = str + sizeof("designer-teleport ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	if (args[4] != 0 || !in_area(args[1], args[2]))
	  goto badcmd;
	unit = find_unit(args[0]);
	if (unit == NULL)
	  goto badcmd;
	unit2 = NULL;
	if (args[3] > 0) {
	    unit2 = find_unit(args[3]);
	    if (unit2 == NULL)
	      goto badcmd;
	} else if (args[3] < 0) {
	    goto badcmd;
	}
	designer_teleport(unit, args[1], args[2], unit2);
    } else if (strncmp(str, "designer-change-side ",
		      sizeof("designer-change-side ") - 1) == 0) {
	p = str + sizeof("designer-change-side ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	if (args[2] != 0 || args[3] != 0 || args[4] != 0)
	  goto badcmd;
	unit = find_unit(args[0]);
	if (unit == NULL)
	  goto badcmd;
	side = side_n(args[1]);
	if (side == NULL)
	  goto badcmd;
	designer_change_side(unit, side);
    } else if (strncmp(str, "designer-disband ",
		      sizeof("designer-disband ") - 1) == 0) {
	p = str + sizeof("designer-disband ") - 1;
	if (!tp_parse_bound_ints(&p, args, 5))
	  goto badcmd;
	if (args[1] != 0 || args[2] != 0 || args[3] != 0 || args[4] != 0)
	  goto badcmd;
	unit = find_unit(args[0]);
	if (unit == NULL)
	  goto badcmd;
	designer_disband(unit);
    } else {
	run_warning("Unknown C packet \"%s\", ignoring", str);
    }
    return;
badcmd:
    run_warning("Malformed C packet \"%s\", ignoring", str);
}

static void
receive_action(char *str)
{
    int unitid = 0, acteeid = 0, type = 0, i;
    int argsi[MAXACTIONARGS] = {0, 0, 0, 0};
    const char *p = (str != NULL ? str : "");
    const char *argtypes;
    int numargs;
    Unit *unit;
    Action tmpaction;

    if (!tp_scan_int(&p, &unitid) || unitid <= 0) {
	run_warning("Malformed A packet \"%s\", ignoring", str ? str : "");
	return;
    }
    if (*p == '/') {
	++p;
	if (!tp_scan_int(&p, &acteeid) || acteeid < 0) {
	    run_warning("Malformed A packet actee, ignoring");
	    return;
	}
    } else {
	acteeid = unitid;
    }
    if (!tp_require_space(&p) || !tp_scan_int(&p, &type)
	|| type < 0 || type >= NUMACTIONTYPES) {
	run_warning("Malformed A packet action type, ignoring");
	return;
    }
    argtypes = actiondefns[type].argtypes;
    if (argtypes == NULL)
      argtypes = "";
    numargs = strlen(argtypes);
    if (numargs > MAXACTIONARGS) {
	run_warning("Too many args for action in A packet, ignoring");
	return;
    }
    if (numargs > 0) {
	if (!tp_require_space(&p)
	    || !tp_parse_bound_ints(&p, argsi, numargs)) {
	    run_warning("Malformed A packet args, ignoring");
	    return;
	}
    } else if (!tp_at_end_spaces(p)) {
	run_warning("Malformed A packet trailing text, ignoring");
	return;
    }
    for (i = 0; i < numargs; ++i) {
	if (!tp_valid_action_arg(argtypes[i], argsi[i])) {
	    run_warning("Invalid arg %d for action in A packet, ignoring",
			argsi[i]);
	    return;
	}
	if (argtypes[i] == 'x' && i + 1 < numargs
	    && argtypes[i + 1] == 'y'
	    && !in_area(argsi[i], argsi[i + 1])) {
	    run_warning("Invalid coordinates in A packet, ignoring");
	    return;
	}
    }
    unit = find_unit(unitid);
    if (unit == NULL) {
#if 1
	notify_all("RUN WARNING: Packet A refers to missing unit #%d, ignoring", unitid);
#else
	run_warning("Packet A refers to missing unit #%d, ignoring", unitid);
#endif
	return;
    }
    if (unit->act == NULL) {
#if 1
	notify_all("RUN WARNING: Packet A refers to non-acting unit %s, ignoring",
		    unit_desig(unit));
#else	
	run_warning("Packet A refers to non-acting unit %s, ignoring",
		    unit_desig(unit));
#endif
	return;
    }
    if (acteeid != 0 && find_unit(acteeid) == NULL) {
	run_warning("Packet A refers to missing actee #%d, ignoring", acteeid);
	return;
    }
    memset(&tmpaction, 0, sizeof(tmpaction));
    tmpaction.actee = acteeid;
    tmpaction.type = (ActionType) type;
    for (i = 0; i < numargs; ++i)
      tmpaction.args[i] = argsi[i];
    /* Lay the action over what is already there; the next run_game
       should actually do it. */
    unit->act->nextaction = tmpaction;
}

static void
receive_task(char *str)
{
    int unitid = 0, pos = 0, tasktype = 0, i;
    int execnum = 0, retrynum = 0;
    int argsi[MAXTASKARGS] = {0, 0, 0, 0, 0, 0};
    const char *p = (str != NULL ? str : "");
    const char *argtypes;
    int numargs;
    Unit *unit;
    Task *task;

    if (!tp_scan_int(&p, &unitid) || unitid <= 0
	|| !tp_require_space(&p) || !tp_scan_int(&p, &pos)
	|| !tp_require_space(&p) || !tp_scan_int(&p, &tasktype)
	|| tasktype < 0 || tasktype >= NUMTASKTYPES
	|| !(pos == ADD_TO_AGENDA_AS_LIFO
	     || pos == ADD_TO_AGENDA_AS_FIFO
	     || pos == CLEAR_AGENDA)
	|| !tp_require_space(&p) || !tp_scan_int(&p, &execnum)
	|| !tp_require_space(&p) || !tp_scan_int(&p, &retrynum)
	|| execnum < SHRT_MIN || execnum > SHRT_MAX
	|| retrynum < SHRT_MIN || retrynum > SHRT_MAX) {
	run_warning("Malformed T packet \"%s\", ignoring", str ? str : "");
	return;
    }
    argtypes = taskdefns[tasktype].argtypes;
    if (argtypes == NULL)
      argtypes = "";
    numargs = strlen(argtypes);
    if (numargs > MAXTASKARGS) {
	run_warning("Too many args for task in T packet, ignoring");
	return;
    }
    if (numargs > 0) {
	if (!tp_require_space(&p)
	    || !tp_parse_bound_ints(&p, argsi, numargs)) {
	    run_warning("Malformed T packet args, ignoring");
	    return;
	}
    } else if (!tp_at_end_spaces(p)) {
	run_warning("Malformed T packet trailing text, ignoring");
	return;
    }
    for (i = 0; i < numargs; ++i) {
	if (!tp_valid_task_arg(argtypes[i], argsi[i])) {
	    run_warning("Invalid arg %d for task in T packet, ignoring",
			argsi[i]);
	    return;
	}
    }
    unit = find_unit(unitid);
    if (unit == NULL) {
#if 1
	notify_all("RUN WARNING: Packet T refers to missing unit #%d, ignoring", unitid);
#else
	run_warning("Packet T refers to missing unit #%d, ignoring", unitid);
#endif
	return;
    }
    if (unit->plan == NULL) {
#if 1
	notify_all("RUN WARNING: Packet T refers to non-planning unit %s, ignoring",
		    unit_desig(unit));
#else	
	run_warning("Packet T refers to non-planning unit %s, ignoring",
		    unit_desig(unit));
#endif
	return;
    }
    task = create_task((TaskType) tasktype);
    if (task == NULL) {
	run_warning("Could not allocate task for T packet, ignoring");
	return;
    }
    task->execnum = (short) execnum;
    task->retrynum = (short) retrynum;
    for (i = 0; i < numargs; ++i)
      task->args[i] = argsi[i];
    add_task(unit, pos, task);
}

static void
receive_player_prop(char *str)
{
    int val = 0, val2 = 0;
    const char *p, *spec;
    Side *side;
    Player *player;

    if (str == NULL)
      return;
    if (strncmp(str, "add ", 4) == 0) {
	spec = str + 4;
	if (!tp_valid_text(spec, FALSE)) {
	    run_warning("Malformed P add packet \"%s\", ignoring", str);
	    return;
	}
	request_additional_side(spec);
    } else if (strncmp(str, "assign ", 7) == 0) {
	{
	    int vals[2] = {0, 0};
	    p = str + 7;
	    if (!tp_parse_bound_ints(&p, vals, 2)) {
		run_warning("Malformed P assign packet \"%s\", ignoring", str);
		return;
	    }
	    val = vals[0];
	    val2 = vals[1];
	}
	side = side_n(val);
	player = find_player(val2);
	if (side != NULL && player != NULL)
	  side->player = player;
	else
	  run_warning("Malformed P assign packet \"%s\", ignoring", str);
    } else {
	run_warning("Unknown P packet \"%s\", ignoring", str);
    }
}

static void
receive_quit(char *str)
{
    int rid = 0;
    const char *p = (str != NULL ? str : "");

    if (!tp_parse_bound_ints(&p, &rid, 1)
	|| !tp_valid_rid(rid) || rid == 0) {
	run_warning("Malformed Q packet \"%s\", ignoring", str ? str : "");
	return;
    }
    Dprintf("Received quit from %d\n", rid);
    online[rid] = FALSE;
    quitter = rid;
}

static void
receive_bugoff(int rid)
{
    Dprintf("Received bug off from host\n");
    master_rid = 0;
    bounced = TRUE;
}

static void
receive_side_prop(char *str)
{
    int id = 0, sn = 0, val = 0;
    int vals[2];
    Side *side;
    Unit *unit;
    const char *p;
    p = (str != NULL ? str : "");

    if (str == NULL)
      return;
    if (!tp_scan_int(&p, &id) || !tp_require_space(&p)) {
	run_warning("Malformed S packet, ignoring");
	return;
    }
    side = side_n(id);
    if (side == NULL) {
	run_warning("Unknown side in S packet \"%s\", ignoring", str);
	return;
    }
    if (strncmp(p, "adjective ", 10) == 0) {
	const char *valstr = p + 10;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_adjective(side, side, (char *) valstr);
    } else if (strncmp(p, "af ", 3) == 0) {
	const char *q = p + 3;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_autofinish(side, val);
    } else if (strncmp(p, "ar ", 3) == 0) {
	const char *q = p + 3;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_autoresearch(side, val);
    } else if (strncmp(p, "ai ", 3) == 0) {
	const char *valstr = p + 3;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_ai(side, valstr);
    } else if (strncmp(p, "colorscheme ", 12) == 0) {
	const char *valstr = p + 12;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_colorscheme(side, side, (char *) valstr);
    } else if (strncmp(p, "controlledby ", 13) == 0) {
	const char *q = p + 13;
	if (!tp_parse_bound_ints(&q, vals, 2))
	  goto badargs;
	sn = vals[0];  val = vals[1];
	if (side_n(sn) == NULL || !tp_valid_flag(val))
	  goto badargs;
	set_controlled_by(side, side_n(sn), val);
    } else if (strncmp(p, "designer ", 9) == 0) {
	const char *q = p + 9;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	if (val)
	  become_designer(side);
	else
	  become_nondesigner(side);
    } else if (strncmp(p, "doctrine ", 9) == 0) {
	const char *valstr = p + 9;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_doctrine(side, valstr);
    } else if (strncmp(p, "draw ", 5) == 0) {
	const char *q = p + 5;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_willing_to_draw(side, val);
    } else if (strncmp(p, "emblemname ", 11) == 0) {
	const char *valstr = p + 11;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_emblemname(side, side, valstr);
    } else if (strncmp(p, "fin ", 4) == 0) {
	const char *q = p + 4;
	if (!tp_parse_bound_ints(&q, &val, 1) || val != 0)
	  goto badargs;
	finish_turn(side);
    } else if (strncmp(p, "longname ", 9) == 0) {
	const char *valstr = p + 9;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_longname(side, side, (char *) valstr);
    } else if (strncmp(p, "name ", 5) == 0) {
	const char *valstr = p + 5;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_name(side, side, (char *) valstr);
    } else if (strncmp(p, "noun ", 5) == 0) {
	const char *valstr = p + 5;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_noun(side, side, (char *) valstr);
    } else if (strncmp(p, "pluralnoun ", 11) == 0) {
	const char *valstr = p + 11;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_pluralnoun(side, side, (char *) valstr);
    } else if (strncmp(p, "resign ", 7) == 0) {
	const char *q = p + 7;
	Side *side2 = NULL;
	if (!tp_parse_bound_ints(&q, &val, 1))
	  goto badargs;
	if (val != -1) {
	    if (val < 0 || side_n(val) == NULL)
	      goto badargs;
	    side2 = side_n(val);
	}
	resign_game(side, side2);
    } else if (strncmp(p, "save ", 5) == 0) {
	const char *q = p + 5;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_willing_to_save(side, val);
    } else if (strncmp(p, "self ", 5) == 0) {
	const char *q = p + 5;
	if (!tp_parse_bound_ints(&q, &val, 1) || val < 0)
	  goto badargs;
	if (val == 0) {
	    /* Explicitly no self unit. */
	} else {
	    unit = find_unit(val);
	    if (unit == NULL)
	      goto badargs;
	    set_side_self_unit(side, unit);
	}
    } else if (strncmp(p, "research_topic ", 15) == 0) {
	const char *q = p + 15;
	if (!tp_parse_bound_ints(&q, &val, 1))
	  goto badargs;
	if (!(val == NOADVANCE || val == NONATYPE || is_advance_type(val)))
	  goto badargs;
	set_side_research_topic(side, val);
    } else if (strncmp(p, "research_goal ", 14) == 0) {
	const char *q = p + 14;
	if (!tp_parse_bound_ints(&q, &val, 1))
	  goto badargs;
	if (!(val == NOADVANCE || val == NONATYPE || is_advance_type(val)))
	  goto badargs;
	set_side_research_goal(side, val);
    } else if (strncmp(p, "shortname ", 10) == 0) {
	const char *valstr = p + 10;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_side_shortname(side, side, (char *) valstr);
    } else if (strncmp(p, "startx ", 7) == 0) {
	const char *q = p + 7;
	if (!tp_parse_bound_ints(&q, &val, 1)
	    || val < SHRT_MIN || val > SHRT_MAX)
	  goto badargs;
	set_side_startx(side, val);
    } else if (strncmp(p, "starty ", 7) == 0) {
	const char *q = p + 7;
	if (!tp_parse_bound_ints(&q, &val, 1)
	    || val < SHRT_MIN || val > SHRT_MAX)
	  goto badargs;
	set_side_starty(side, val);
    } else if (strncmp(p, "trust ", 6) == 0) {
	const char *q = p + 6;
	if (!tp_parse_bound_ints(&q, vals, 2))
	  goto badargs;
	sn = vals[0];  val = vals[1];
	if (side_n(sn) == NULL || !tp_valid_flag(val))
	  goto badargs;
	set_trust(side, side_n(sn), val);
    } else {
	run_warning("Unknown S packet \"%s\", ignoring", p);
    }
    return;
badargs:
    run_warning("Malformed arguments in S packet \"%s\", ignoring", str);
    return;
badstr:
    run_warning("Invalid string in S packet \"%s\", ignoring", str);
    return;
}

static void
receive_unit_prop(char *str)
{
    int sid = 0, uid = 0, val = 0, val2 = 0;
    int vals[6];
    int nvals = 0, i;
    Unit *unit;
    Side *side;
    Side *updside;
    const char *p = (str != NULL ? str : "");

    if (str == NULL)
      return;
    if (!tp_scan_int(&p, &sid) || !tp_require_space(&p)
	|| !tp_scan_int(&p, &uid) || !tp_require_space(&p)) {
	run_warning("Malformed U packet, ignoring");
	return;
    }
    if (sid == -1) {
	side = NULL;
    } else {
	side = side_n(sid);
	if (side == NULL) {
	    run_warning("Unknown side in U packet, ignoring");
	    return;
	}
    }
    if (uid <= 0) {
	run_warning("Invalid unit id in U packet, ignoring");
	return;
    }
    unit = find_unit(uid);
    if (unit == NULL) {
#if 1
	notify_all("RUN WARNING: Packet with invalid unit id %d, ignoring packet", uid);
#else
	run_warning("Packet with invalid unit id %d, ignoring packet", uid);
#endif
	return;
    }
    updside = (side != NULL ? side : unit->side);
    if (strncmp(p, "ai ", 3) == 0) {
	const char *q = p + 3;
	if (!tp_parse_bound_ints(&q, vals, 2)
	    || !tp_valid_flag(vals[0]) || !tp_valid_flag(vals[1]))
	  goto badargs;
	set_unit_ai_control(side, unit, vals[0], vals[1]);
    } else if (strncmp(p, "clragenda ", 10) == 0) {
	const char *q = p + 10;
	if (!tp_parse_bound_ints(&q, &val, 1) || val != 0)
	  goto badargs;
	clear_task_agenda(unit);
    } else if (strncmp(p, "clroutcome ", 11) == 0) {
	const char *q = p + 11;
	if (!tp_parse_bound_ints(&q, &val, 1) || val != 0)
	  goto badargs;
	clear_task_outcome(unit);
    } else if (strncmp(p, "delay ", 6) == 0) {
	const char *q = p + 6;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	delay_unit(unit, val);
    } else if (strncmp(p, "disband ", 8) == 0) {
	const char *q = p + 8;
	if (!tp_parse_bound_ints(&q, &val, 1) || val != 0)
	  goto badargs;
	if (updside == NULL)
	  goto badargs;
	disband_unit(updside, unit);
    } else if (strncmp(p, "forcereplan ", 12) == 0) {
	const char *q = p + 12;
	if (!tp_parse_bound_ints(&q, &val, 1) || val != 0)
	  goto badargs;
	force_replan(unit);
    } else if (strncmp(p, "formation ", 10) == 0) {
	const char *q = p + 10;
	Unit *leader = NULL;
	if (!tp_parse_bound_ints(&q, vals, 5))
	  goto badargs;
	if (vals[1] < SHRT_MIN || vals[1] > SHRT_MAX
	    || vals[2] < SHRT_MIN || vals[2] > SHRT_MAX
	    || vals[3] < SHRT_MIN || vals[3] > SHRT_MAX
	    || vals[4] < SHRT_MIN || vals[4] > SHRT_MAX
	    || vals[0] < 0)
	  goto badargs;
	if (vals[0] != 0) {
	    leader = find_unit(vals[0]);
	    if (leader == NULL || !in_play(leader))
	      goto badargs;
	}
	if (unit->plan == NULL || !in_play(unit))
	  goto badargs;
	set_formation(unit, leader, vals[1], vals[2], vals[3], vals[4]);
    } else if (strncmp(p, "maingoal ", 9) == 0) {
	const char *q = p + 9;
	Goal *goal = NULL;
	GoalType gtype;
	short gargs[MAXGOALARGS] = {0, 0, 0, 0, 0};
	const char *argtypes;
	int nargtypes;

	if (!tp_parse_int_list_strict(&q, vals, 6, &nvals)
	    || (nvals != 5 && nvals != 6))
	  goto badargs;
	gtype = (GoalType) vals[0];
	if ((int) gtype < 0 || (int) gtype >= g_t_dummy)
	  goto badargs;
	if (gtype != GOAL_NO) {
	    for (i = 0; i < nvals - 1; ++i) {
		if (vals[i + 1] < SHRT_MIN || vals[i + 1] > SHRT_MAX)
		  goto badargs;
		gargs[i] = (short) vals[i + 1];
	    }
	    argtypes = goaldefns[(int) gtype].argtypes;
	    if (argtypes == NULL)
	      argtypes = "";
	    nargtypes = strlen(argtypes);
	    if (nargtypes > MAXGOALARGS)
	      goto badargs;
	    if (!tp_valid_goal_semantics(gtype, argtypes, gargs, nargtypes))
	      goto badargs;
	    goal = create_goal(gtype, side, TRUE);
	    if (goal == NULL) {
		run_warning("Could not allocate goal in U packet, ignoring");
		return;
	    }
	    for (i = 0; i < MAXGOALARGS; ++i)
	      goal->args[i] = gargs[i];
	}
	set_unit_main_goal(side, unit, goal);
    } else if (strncmp(p, "curadvance ", 11) == 0) {
	const char *q = p + 11;
	if (!tp_parse_bound_ints(&q, &val, 1)
	    || !(val == NOADVANCE || val == DONE || val == NONATYPE
		 || is_advance_type(val)))
	  goto badargs;
	set_unit_curadvance(side, unit, val);
    } else if (strncmp(p, "researchdone ", 13) == 0) {
	const char *q = p + 13;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_unit_researchdone(side, unit, val);
    } else if (strncmp(p, "name ", 5) == 0) {
	const char *valstr = p + 5;
	if (!tp_valid_text(valstr, TRUE))
	  goto badstr;
	set_unit_name(updside, unit, (char *) valstr);
    } else if (strncmp(p, "plan ", 5) == 0) {
	const char *q = p + 5;
	if (!tp_parse_bound_ints(&q, &val, 1)
	    || val < 0 || val >= NUMPLANTYPES)
	  goto badargs;
	set_unit_plan_type(side, unit, val);
    } else if (strncmp(p, "resv ", 5) == 0) {
	const char *q = p + 5;
	if (!tp_parse_bound_ints(&q, vals, 2)
	    || !tp_valid_flag(vals[0]) || !tp_valid_flag(vals[1]))
	  goto badargs;
	set_unit_reserve(side, unit, vals[0], vals[1]);
    } else if (strncmp(p, "sleep ", 6) == 0) {
	const char *q = p + 6;
	if (!tp_parse_bound_ints(&q, vals, 2)
	    || !tp_valid_flag(vals[0]) || !tp_valid_flag(vals[1]))
	  goto badargs;
	set_unit_asleep(side, unit, vals[0], vals[1]);
    } else if (strncmp(p, "waittrans ", 10) == 0) {
	const char *q = p + 10;
	if (!tp_parse_bound_ints(&q, &val, 1) || !tp_valid_flag(val))
	  goto badargs;
	set_unit_waiting_for_transport(side, unit, val);
    } else {
	run_warning("Unknown U packet \"%s\", ignoring", p);
    }
    return;
badargs:
    run_warning("Malformed arguments in U packet \"%s\", ignoring", str);
    return;
badstr:
    run_warning("Invalid string in U packet \"%s\", ignoring", str);
    return;
}

static void
receive_world_prop(char *str)
{
    int id = 0, x = 0, y = 0, a1 = 0, a2 = 0, a3 = 0, a4 = 0;
    int vals[7];
    const char *sp, *p;
    Side *side;
    char layer[32];
    size_t llen;

    if (str == NULL)
      return;
    sp = strchr(str, ' ');
    if (sp == NULL || sp == str) {
	run_warning("Malformed W packet \"%s\", ignoring", str);
	return;
    }
    llen = (size_t) (sp - str);
    if (llen == 0 || llen >= sizeof(layer)) {
	run_warning("Malformed W packet \"%s\", ignoring", str);
	return;
    }
    memcpy(layer, str, llen);
    layer[llen] = '\0';
    p = sp + 1;
    if (!tp_parse_bound_ints(&p, vals, 7)) {
	run_warning("Malformed W packet \"%s\", ignoring", str);
	return;
    }
    id = vals[0];  x = vals[1];  y = vals[2];
    a1 = vals[3];  a2 = vals[4];  a3 = vals[5];  a4 = vals[6];
    if (!in_area(x, y))
      goto badargs;
    if (strcmp(layer, "user") == 0) {
	Unit *unit;

	if ((id != 0 && side_n(id) == NULL)
	    || a2 != 0 || a3 != 0 || a4 != 0)
	  goto badargs;
	unit = find_unit(a1);
	if (unit == NULL)
	  goto badargs;
	toggle_user_at(unit, x, y);
	return;
    }
    side = side_n(id);
    if (side == NULL) {
	run_warning("Unknown side in W packet \"%s\", ignoring", str);
	return;
    }
    if (strcmp(layer, "cell") == 0) {
	if (!tp_valid_radius(a1) || !is_terrain_type(a2)
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_cell(side, x, y, a1, a2);
    } else if (strcmp(layer, "bord") == 0) {
	if (a1 < 0 || a1 >= NUMDIRS || !is_terrain_type(a2)
	    || (a3 < -1 || a3 > 1) || a4 != 0)
	  goto badargs;
	paint_border(side, x, y, a1, a2, a3);
    } else if (strcmp(layer, "conn") == 0) {
	if (a1 < 0 || a1 >= NUMDIRS || !is_terrain_type(a2)
	    || (a3 < -1 || a3 > 1) || a4 != 0)
	  goto badargs;
	paint_connection(side, x, y, a1, a2, a3);
    } else if (strcmp(layer, "coat") == 0) {
	if (!tp_valid_radius(a1) || !is_terrain_type(a2)
	    || !(a3 == 0 || a3 == 1) || a4 != 0)
	  goto badargs;
	paint_coating(side, x, y, a1, a2, a3);
    } else if (strcmp(layer, "peop") == 0) {
	if (!tp_valid_radius(a1)
	    || !(a2 == NOBODY
		 || (a2 >= 0 && a2 <= MAXSIDES && side_n(a2) != NULL))
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_people(side, x, y, a1, a2);
    } else if (strcmp(layer, "ctrl") == 0) {
	if (!tp_valid_radius(a1)
	    || !(a2 == NOCONTROL
		 || (a2 >= 0 && a2 <= MAXSIDES && side_n(a2) != NULL))
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_control(side, x, y, a1, a2);
    } else if (strcmp(layer, "feat") == 0) {
	if (!tp_valid_radius(a1)
	    || a2 < 0 || a2 > SHRT_MAX
	    || (a2 != 0 && find_feature(a2) == NULL)
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_feature(side, x, y, a1, a2);
    } else if (strcmp(layer, "elev") == 0) {
	if (!tp_valid_radius(a1) || !(a2 == 0 || a2 == 1)
	    || a3 < SHRT_MIN || a3 > SHRT_MAX
	    || a4 < 0 || a4 > 16000)
	  goto badargs;
	paint_elevation(side, x, y, a1, a2, a3, a4);
    } else if (strcmp(layer, "temp") == 0) {
	if (!tp_valid_radius(a1)
	    || a2 < SHRT_MIN || a2 > SHRT_MAX
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_temperature(side, x, y, a1, a2);
    } else if (strcmp(layer, "m") == 0) {
	if (!tp_valid_radius(a1) || !is_material_type(a2)
	    || a3 < 0 || a3 > SHRT_MAX || a4 != 0)
	  goto badargs;
	paint_material(side, x, y, a1, a2, a3);
    } else if (strcmp(layer, "clouds") == 0) {
	if (!tp_valid_radius(a1) || a2 < 0 || a2 > 4
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_cloud_layer(side, x, y, a1, 0, a2);
    } else if (strcmp(layer, "cloud-bottoms") == 0) {
	if (!tp_valid_radius(a1)
	    || a2 < SHRT_MIN || a2 > SHRT_MAX
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_cloud_layer(side, x, y, a1, 1, a2);
    } else if (strcmp(layer, "cloud-heights") == 0) {
	if (!tp_valid_radius(a1)
	    || a2 < SHRT_MIN || a2 > SHRT_MAX
	    || a3 != 0 || a4 != 0)
	  goto badargs;
	paint_cloud_layer(side, x, y, a1, 2, a2);
    } else if (strcmp(layer, "wind") == 0) {
	if (!tp_valid_radius(a1)
	    || a2 < 0 || a2 >= NUMDIRS
	    || a3 < 0 || a3 > 4095 || a4 != 0)
	  goto badargs;
	paint_winds(side, x, y, a1, a2, a3);
    } else {
	run_warning("Unknown W packet \"%s\", ignoring", str);
	return;
    }
    return;
badargs:
    run_warning("Malformed arguments in W packet \"%s\", ignoring", str);
}

static void
receive_run_game(char *str)
{
    int maxactions = 0, newsernum = 0;
    long rs = 0;
    const char *p = (str != NULL ? str : "");

    if (!tp_scan_int(&p, &maxactions) || !tp_require_space(&p)
	|| !tp_scan_int(&p, &newsernum) || !tp_require_space(&p)
	|| !tp_scan_integer(&p, &rs) || !tp_at_end_spaces(p)
	|| maxactions < 0 || newsernum < 0
	|| !tp_valid_randstate(rs)) {
	run_warning("Malformed X packet \"%s\", ignoring", str ? str : "");
	return;
    }
    new_randstate = rs;
    set_g_run_serial_number(newsernum);
    if (new_randstate != randstate) {
	Dprintf("Rand state change: %ld -> %ld\n", randstate, new_randstate);
    } else {
	Dprintf("Rand state matches\n");
    }
    randstate = new_randstate;
    /* This where non-masters actually call run_game. */
    run_game(maxactions);
}

static void
receive_game_checksum(char *str)
{
    int before_run = FALSE, other_rid = 0, other_csum = 0, our_csum;
    const char *p = (str != NULL ? str : "");

    if (*p == 'a') {
	before_run = TRUE;
	++p;
    }
    if (!tp_scan_int(&p, &other_rid) || !tp_require_space(&p)
	|| !tp_scan_int(&p, &other_csum) || !tp_at_end_spaces(p)) {
	run_warning("Malformed Z packet \"%s\", ignoring", str ? str : "");
	return;
    }
    if (other_rid < 1 || other_rid > MAXSIDES) {
	run_warning("Invalid rid in Z packet \"%s\", ignoring", str ? str : "");
	return;
    }
    our_csum = game_checksum();
    if (our_csum != other_csum) {
	/* If we're about to lose, make sure the master knows about it. */
	if (my_rid != master_rid
	    && master_rid >= 1 && master_rid <= MAXSIDES)
	  send_game_checksum_error(master_rid, our_csum, other_csum);
	/* This would be a warning normally, but being out of sync
	   isn't always a real problem apparently... */
	notify_all("Game is out of sync! (received %d from %d, computed %d%s)",
		    other_csum, other_rid, our_csum,
		    (before_run ? ", before run_game" : ""));
	Dprintf("Game is out of sync! (received %d from %d, computed %d%s)\n",
		other_csum, other_rid, our_csum, 
		(before_run ? ", before run_game" : ""));
	if (!dumped_checksums) {
		snprintf(tmpbuf, BUFSIZE,
			"CLIENT (rid %d) checksums at first sync error:", 
			my_rid);
		dump_checksums(tmpbuf);
	    	dumped_checksums = TRUE;
    		notify_all("Checksums dumped into Xconq-Client.Csums");
		Dprintf("Checksums dumped into Xconq-Client.Csums\n");
	}
    }
}

/* Compute a single integer derived from the contents of the game state. */

#define add_int_to_checksum(cs, x) ((cs) += (x));

int
game_checksum(void)
{
    int csum, i;
    Side *side;
    Unit *unit;
    Plan *plan;
    Task *task;

    csum = 0;
    for_all_sides(side) {
	add_int_to_checksum(csum, side->id);
	add_int_to_checksum(csum, side->self_unit_id);
	add_int_to_checksum(csum, side->controlled_by_id);
	add_int_to_checksum(csum, side->ingame);
	add_int_to_checksum(csum, side->everingame);
	add_int_to_checksum(csum, side->status);
	add_int_to_checksum(csum, side->willingtodraw);
	add_int_to_checksum(csum, side->autofinish);
	add_int_to_checksum(csum, side->finishedturn);
	add_int_to_checksum(csum, side->advantage);
    }
    for_all_units(unit) {
	add_int_to_checksum(csum, unit->id);
	add_int_to_checksum(csum, unit->number);
	add_int_to_checksum(csum, unit->x);
	add_int_to_checksum(csum, unit->y);
	add_int_to_checksum(csum, unit->z);
	add_int_to_checksum(csum, unit->hp);
	if (unit->transport) {
	    add_int_to_checksum(csum, unit->transport->id);
	}
        add_int_to_checksum(csum, unit->creation_id);
	plan = unit->plan;
	if (unit->plan) {
	    add_int_to_checksum(csum, plan->type);
	    add_int_to_checksum(csum, plan->asleep);
	    add_int_to_checksum(csum, plan->reserve);
	    add_int_to_checksum(csum, plan->delayed);
	    add_int_to_checksum(csum, plan->waitingfortasks);
	    add_int_to_checksum(csum, plan->aicontrol);
	    for_all_tasks(plan, task) {
		add_int_to_checksum(csum, task->type);
		for (i = 0; i < MAXTASKARGS; ++i)
		  add_int_to_checksum(csum, task->args[i]);
		add_int_to_checksum(csum, task->execnum);
		add_int_to_checksum(csum, task->retrynum);
	    }
	}
    }
    return csum;
}

/* Checksums go to a file. */

static void
csum_printf(const char *str, ...)
{
	va_list ap;

	if (cfp == NULL)
	  return;
	va_start(ap, str);
	vfprintf(cfp, str, ap);
	va_end(ap);
}


void
dump_checksums(char *str)
{
	Side *side;
	Unit *unit;
	Plan *plan;
	Task *task;
	int i;

	if (my_rid == 0) {
		/* Should never happen. */
		cfp = open_file("Xconq.Csums", "a");
	} else if (my_rid == master_rid) {
		cfp = open_file("Xconq-Master.Csums", "a");
	} else {
		cfp = open_file("Xconq-Client.Csums", "a");
	}
	if (cfp == NULL)
	  return;
	csum_printf("%s\n\n", (str != NULL ? str : ""));
	csum_printf("GAME  %s\n\n",
		    (mainmodule != NULL && mainmodule->name != NULL
		     ? mainmodule->name : ""));
	csum_printf("TURN %d  RUN #%d\n\n", g_turn(), g_run_serial_number());
	csum_printf("RANDSTATE %ld\n\n", randstate);
	for_all_sides(side) {
		csum_printf("SIDE %d %s\n", side->id, 
			    shortest_side_title(side, tmpbuf));
		csum_printf("self_unit_id %d\n", side->self_unit_id);
		csum_printf("controlled_by_id %d\n", side->controlled_by_id);
		csum_printf("ingame %d\n", side->ingame);
		csum_printf("everingame %d\n", side->everingame);
		csum_printf("status %d\n", side->status);
		csum_printf("willingtodraw %d\n", side->willingtodraw);
		csum_printf("autofinish %d\n", side->autofinish);
		csum_printf("finishedturn %d\n", side->finishedturn);
		csum_printf("advantage %d\n\n", side->advantage);
	}
	for_all_units(unit) {
		csum_printf("UNIT #%d %s\n", unit->id, short_unit_handle(unit));
		csum_printf("side %d\n", unit->side->id);
		csum_printf("type %s\n", u_type_name(unit->type));
		csum_printf("number %d\n", unit->number);
		csum_printf("x %d\n", unit->x);
		csum_printf("y %d\n", unit->y);
		csum_printf("z %d\n", unit->z);
		csum_printf("hp %d\n", unit->hp);
		if (unit->transport) {
			csum_printf("transport %d\n", unit->transport->id);
		}
		plan = unit->plan;
		if (unit->plan) {
		        /* csum_printf("	PLAN %s\n", capitalize(plantypenames[plan->type])); */
			if (plan->type >= 0 && plan->type < NUMPLANTYPES)
			  csum_printf("	PLAN %s\n",
				      plantypenames[plan->type]);
			csum_printf("	asleep %d\n", plan->asleep);
			csum_printf("	reserve %d\n", plan->reserve);
			csum_printf("	delayed %d\n", plan->delayed);
			csum_printf("	waitingfortasks %d\n", plan->waitingfortasks);
			csum_printf("	aicontrol %d\n", plan->aicontrol);
			for_all_tasks(plan, task) {
			  /* csum_printf("\t\tTASK %s\n", capitalize(taskdefns[task->type].display_name)); */
				if (task->type >= 0
				    && task->type < NUMTASKTYPES)
				  csum_printf("\t\tTASK %s\n",
					      taskdefns[task->type].display_name);
				for (i = 0; i < MAXTASKARGS; ++i) {
					csum_printf("		args %d: %d\n", i, task->args[i]);
				}
				csum_printf("		execnum %d\n", task->execnum);
				csum_printf("		retrynum %d\n", task->retrynum);
			}
		}
		csum_printf("\n");
	}
	fclose(cfp);
	cfp = NULL;
}

static void
receive_error(int id, char *str)
{
    if (!tp_valid_text(str, FALSE)) {
	run_warning("Malformed E packet, ignoring");
	return;
    }
    /* (should decode specific types of errors?) */
    notify_all("Error from #%d, \"%s\"", id, str);
    Dprintf("Error from #%d, \"%s\"\n", id, str);

    if (!dumped_checksums) {
	snprintf(tmpbuf, BUFSIZE,
		"MASTER (rid %d) checksums at first sync error:", my_rid);
	dump_checksums(tmpbuf);
	dumped_checksums = TRUE;
	notify_all("Checksums dumped into Xconq-Master.Csums");
	Dprintf("Checksums dumped into Xconq-Master.Csums\n");
    }
}

static void
receive_remote_program(char *str)
{
    int rid = 0;
    const char *p = (str != NULL ? str : "");
    const char *spec;

    if (!tp_scan_int(&p, &rid) || rid < 1 || rid > MAXSIDES
	|| !tp_take_space(&p)) {
	run_warning("Malformed p packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    spec = p;
    if (!tp_valid_text(spec, FALSE) || strlen(spec) > BUFSIZE - 8) {
	run_warning("Malformed p packet spec \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    numremotes = max(rid, numremotes);
    online[rid] = TRUE;
    if (remote_player_specs[rid] != NULL)
      free(remote_player_specs[rid]);
    remote_player_specs[rid] = copy_string(spec);
    /* (should do with a function pointer) */
    add_remote_locally(rid, spec);
}

static void
receive_chat(char *str)
{
    int rid = 0;
    const char *p = (str != NULL ? str : "");
    const char *text;
    char chatbuf[PACKETBUFSIZE + 2];

    if (!tp_scan_int(&p, &rid) || rid < 0 || rid > MAXSIDES
	|| !tp_take_space(&p)) {
	run_warning("Malformed c packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    text = p;
    if (!tp_valid_chat_text(text, FALSE)) {
	run_warning("Malformed chat text in c packet, ignoring");
	return;
    }
    if (strlen(text) >= sizeof(chatbuf)) {
	run_warning("Chat message too long, ignoring");
	return;
    }
    snprintf(chatbuf, sizeof(chatbuf), "%s", text);
    /* (should do with a function pointer) */
    send_chat(rid, chatbuf);
}

static int
tp_valid_variant(int which)
{
    int i;

    if (mainmodule == NULL || mainmodule->variants == NULL || which < 0)
      return FALSE;
    for (i = 0; i < 10000; ++i) {
	if (mainmodule->variants[i].id == lispnil)
	  break;
	if (i == which)
	  return TRUE;
    }
    return FALSE;
}

static void
receive_variant_setting(char *str)
{
    int vals[4] = {0, 0, 0, 0};
    const char *p;

    if (str == NULL || str[0] != ' ') {
	run_warning("Malformed v packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    p = str + 1;
    if (!tp_parse_bound_ints(&p, vals, 4)
	|| !tp_valid_variant(vals[0])) {
	run_warning("Malformed v packet \"%s\", ignoring",
		    str ? str : "");
	return;
    }
    set_variant_value(vals[0], vals[1], vals[2], vals[3]);
    if (update_variant_callback)
      (*update_variant_callback)(vals[0]);
}

static void
receive_assignment_setting(char *str)
{
    int n = 0, n2 = 0, val = 0;
    int vals[2] = {0, 0};
    const char *p;
    const char *q;
    char *spec;
    Player *player;

    if (str == NULL)
      return;
    /* Handle the legacy form "a remove <n>" (which has no leading
       assignment index). */
    q = str;
    while (*q == ' ')
      ++q;
    if (strncmp(q, "remove ", 7) == 0) {
	p = q + 7;
	if (!tp_parse_bound_ints(&p, &n, 1)
	    || n < 0 || n > MAXSIDES || assignments == NULL) {
	    run_warning("Malformed a remove packet \"%s\", ignoring", str);
	    return;
	}
	remove_side_and_player(n);
	if (update_assignment_callback) {
	    for (n2 = n; n2 <= numsides + 1 && n2 <= MAXSIDES; ++n2)
	      (*update_assignment_callback)(n2);
	}
	if (update_assignment_callback && n >= 0 && n <= MAXSIDES)
	  (*update_assignment_callback)(n);
	return;
    }
    p = q;
    if (!tp_scan_int(&p, &n) || n < 0 || n > MAXSIDES
	|| !tp_require_space(&p)) {
	run_warning("Malformed a packet \"%s\", ignoring", str);
	return;
    }
    if (strcmp(p, "add") == 0) {
	n = add_side_and_player();
    } else if (strncmp(p, "remove ", 7) == 0) {
	p += 7;
	if (!tp_parse_bound_ints(&p, &val, 1) || val < 0 || val > MAXSIDES) {
	    run_warning("Malformed a remove packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments == NULL) {
	    run_warning("Invalid assignment table in a remove packet");
	    return;
	}
	remove_side_and_player(val);
	if (update_assignment_callback) {
	    for (n2 = val; n2 <= numsides + 1 && n2 <= MAXSIDES; ++n2)
	      (*update_assignment_callback)(n2);
	}
	n = val;
    } else if (strncmp(p, "advantage ", 10) == 0) {
	p += 10;
	if (!tp_parse_bound_ints(&p, &val, 1)
	    || val < SHRT_MIN || val > SHRT_MAX) {
	    run_warning("Malformed a advantage packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments != NULL)
	  set_player_advantage(n, val);
    } else if (strncmp(p, "ai ", 3) == 0) {
	const char *aitype = p + 3;
	if (!tp_valid_text(aitype, TRUE)) {
	    run_warning("Malformed a ai packet \"%s\", ignoring", str);
	    return;
	}
	if (!empty_string(aitype) && find_ai_type(aitype) == 0) {
	    run_warning("Unknown AI type in a packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments != NULL)
	  set_ai_for_player(n, aitype);
    } else if (strncmp(p, "exchange ", 9) == 0) {
	int res;
	p += 9;
	if (!tp_parse_bound_ints(&p, &val, 1)
	    || !(val == -1 || (val >= 0 && val <= MAXSIDES))) {
	    run_warning("Malformed a exchange packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments == NULL) {
	    run_warning("Invalid assignment table in a exchange packet");
	    return;
	}
	res = exchange_players(n, val);
	if (update_assignment_callback && res >= 0 && res <= MAXSIDES)
	  (*update_assignment_callback)(res);
    } else if (strncmp(p, "rename ", 7) == 0) {
	p += 7;
	if (!tp_parse_bound_ints(&p, &val, 1)
	    || val < -1 || (val >= 0 && val >= length(g_side_lib()))) {
	    run_warning("Malformed a rename packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments != NULL && n >= 0 && n <= MAXSIDES
	    && assignments[n].side != NULL)
	  rename_side_for_player(n, val);
    } else if (strncmp(p, "update ", 7) == 0) {
	const char *specstr = p + 7;
	if (!tp_valid_text(specstr, FALSE)) {
	    run_warning("Malformed a update packet \"%s\", ignoring", str);
	    return;
	}
	if (assignments != NULL) {
	    player = find_player(n);
	    if (player == NULL)
	      player = add_player();
	    if (player != NULL) {
		spec = copy_string(specstr);
		parse_player_spec(player, spec);
		free(spec);
	    }
	}
    } else {
	run_warning("Assignment packet \"%s\" not recognized, ignoring", str);
	return;
    }
    if (n >= 0 && n <= MAXSIDES) {
	/* Most settings affect the same assignment, so always update it
	   here. */
	if (update_assignment_callback)
	  (*update_assignment_callback)(n);
    }
}

/* Convert hex digit A to a number.  */

static int
fromhex(int a)
{
    if (a >= '0' && a <= '9')
      return a - '0';
    else if (a >= 'a' && a <= 'f')
      return a - 'a' + 10;
    else 
      run_warning ("Reply contains invalid hex digit %d", a);
    return 0;
}

/* Convert number NIB to a hex digit.  */

static int
tohex(int nib)
{
    if (nib < 10)
      return '0' + nib;
    else
      return 'a' + nib - 10;
}

/* (this routine is almost certainly incorrect now - only used on Macs) */
/* Wrong. This code is being used by the x11 interface. */

static void send_assignment(int id, Side *side, Player *player);
static void send_randstate(int id);
                                                  
void
download_to_player(Player *player)
{
    int i;

    download_game_module(player->rid);
    /* Send it the current list of side/player assignments. */
    for (i = 0; i < numsides; ++i) {
	send_assignment(player->rid, assignments[i].side,
					assignments[i].player);
    }
                                                  
    /* Make it run everything up to the player setup phase. */
    send_randstate(player->rid);
    /* If errors, should set player rid back to zero */                                                  
 }

void
send_assignment(int rid, Side *side, Player *player)
{
    snprintf(spbuf, BUFSIZE, "Passign %d %d", side->id, player->id);
    send_packet(rid, spbuf);                                               
 }

void
send_randstate(int rid)
{
    snprintf(spbuf, BUFSIZE, "R%ld", randstate);
    send_packet(rid, spbuf);                                              
 }
