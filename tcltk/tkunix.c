/* The main program of the X11 interface to Xconq.
   Copyright (C) 1987-1989, 1991-2000 Stanley T. Shebs.

Xconq is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.  See the file COPYING.  */

#include "conq.h"
#include "kpublic.h"
#include "cmdline.h"

#include "tcltk/tkconq.h"

extern int use_stdio;

int blinking_curunit = FALSE;

#include <unistd.h>

#ifdef UNIX
#include <X11/extensions/Xrandr.h>
#endif

/* Local function declarations. */

static void accept_all_remotes(void);
static int handle_x_error(Display *dpy, XErrorEvent *evt);
static int handle_xio_error(Display *dpy);
#ifdef UNIX
static int find_monitor_geometry(Display *dpy, int px, int py,
                                 int *mx, int *my, int *mw, int *mh);
#endif

/* The main program. */

int
main(int argc, char *argv[])
{
	extern uid_t games_uid;

	use_stdio = TRUE;
	/* Dummy reference to get libraries pulled in */
	if (argc == -1)
	    cmd_error(NULL, NULL);
	/* Shift to being the user that started the game. */
	games_uid = geteuid();
	if (setuid(getuid()) != 0) {
	    perror("setuid");
	}
	init_library_path(NULL);
	/* Fiddle with game module structures. */
	clear_game_modules();
#ifdef DEBUGGING
	init_debug_to_stdout();
#endif /* DEBUGGING */
	/* Set up empty data structures. */
	init_data_structures();

	parse_command_line(argc, argv, general_options);
	parse_command_line(argc, argv, variant_options);
	parse_command_line(argc, argv, player_options);
	/* Complain about anything that's left. */
	parse_command_line(argc, argv, leftover_options);

	if (argc > 1) {
		/* We're probably typing in a command line, use stdout. */
		printf("\n              Welcome to X11 Xconq version %s\n\n", version_string());
		printf("%s", license_string());
		print_any_news();
	} else {
		/* Total GUI-ness this way. */
		option_popup_new_game_dialog = TRUE;
	}

	initial_ui_init();

	if (option_popup_new_game_dialog) {
		/* Do all game setup via the GUI. */
		popup_game_dialog();
	} else if (option_game_to_join != NULL) {
		/* Joining a game, using the command line. */
		/* (should detect attempts to ask for options that will be ignored) */
		/* (should be able to ask for position among sides) */
		int rslt = try_join_game(option_game_to_join);

		if (rslt == FALSE) {
			fprintf(stderr, "No response from host at \"%s\"\n", option_game_to_join);
		    	exit(1);
		} else if (rslt == DONE) {
			fprintf(stderr, "Cannot join ongoing game at \"%s\"\n", option_game_to_join);
		    	exit(1);
		}
		printf("Connected to game host\n");
		/* Keep talking to the host until the game is all set up. */
		while (current_stage != game_ready_stage) {
		    	receive_data(0, MAXPACKETS);
		}
		launch_game();
	} else {
		/* Hosting a game from the command line, or else playing solo. */
		if (option_game_to_host != NULL) {
			/* Collect the programs that will participate in game
			setup (more may come later, after the game has
			started, if the game module allows it). */
		    	host_the_game(option_game_to_host);
		    	accept_all_remotes();
		}
		start_game_load_stage();
		load_all_modules();
		check_game_validity();
		if (my_rid > 0 && my_rid == master_rid) {
		    	broadcast_game_module();
		}
		interpret_variants();
		set_variants_from_options();
		start_player_pre_setup_stage();
		set_players_from_options();
		start_player_setup_stage();
		launch_game();
	}
	if (!option_popup_new_game_dialog)
	    print_instructions();
	/* At this point we know we can use popups instead of stdio for
	warnings and messages and such. */
	use_stdio = FALSE;
	/* Go into the main play loop. */
	ui_mainloop();

	/* Humor the compiler. */
	return 0;
}

/* The default (human) player is the current user on the current display. */

Player *
add_default_player(void)
{
    Player *player = add_player();
    
    player->name = getenv("USER");
    player->configname = getenv("XCONQCONFIG");
    player->displayname = getenv("DISPLAY");
    return player;
}

void
make_default_player_spec(void)
{
    if (default_player_spec == NULL)
      default_player_spec = (char *)xmalloc(BUFSIZE);
    default_player_spec[0] = '\0';
    if (!empty_string(getenv("USER"))) {
	strncpy(default_player_spec, getenv("USER"), 
						   BUFSIZE - 2);
	strcat(default_player_spec, "@");
    }
    if (!empty_string(raw_default_player_spec)
	&& raw_default_player_spec[0] == '@') {
	strncat(default_player_spec, raw_default_player_spec, 
						   BUFSIZE - strlen(default_player_spec) - 1);
    } else if (!empty_string(getenv("DISPLAY"))) {
	strncat(default_player_spec, getenv("DISPLAY"), 
						   BUFSIZE - strlen(default_player_spec) - 1);
    }
}

/* Wait for all the players to join, set up each one as it comes in. */

static void
accept_all_remotes(void)
{
    int lastcount;
    extern int option_num_to_wait_for;

    /* (should error?) */
    if (option_num_to_wait_for <= 0)
      return;
    numremotewaiting = option_num_to_wait_for;
    printf("Now waiting for %d to join\n", numremotewaiting);
    while (numremotes < (option_num_to_wait_for + 1)) {
	lastcount = numremotes;
	receive_data(0, MAXPACKETS);
	if (numremotes != lastcount) {
	    numremotewaiting = (option_num_to_wait_for - (numremotes - 1));
	    printf("Now waiting for %d to join\n", numremotewaiting);
	}
    }
}

void
init_x_signal_handlers(void)
{
    XSetErrorHandler(handle_x_error);
    XSetIOErrorHandler(handle_xio_error);
}

#ifdef UNIX

/* Return the geometry of the X monitor containing the given root-window
   coordinates.  RandR 1.5 monitor objects give the true logical monitor
   layout (including XWayland); fall back to RandR CRTCs on older servers.
   If no monitor can be queried, or the point is not in any reported
   monitor, return the primary/first monitor, or the full X screen. */

static void
fallback_monitor_geometry(Display *dpy, int *mx, int *my, int *mw, int *mh)
{
    int screen = DefaultScreen(dpy);

    *mx = 0;
    *my = 0;
    *mw = DisplayWidth(dpy, screen);
    *mh = DisplayHeight(dpy, screen);
}

static void
set_monitor_geometry(int x, int y, int w, int h,
                     int *mx, int *my, int *mw, int *mh)
{
    *mx = x;
    *my = y;
    *mw = w;
    *mh = h;
}

static int
find_monitor_geometry(Display *dpy, int px, int py,
                      int *mx, int *my, int *mw, int *mh)
{
    Window root = DefaultRootWindow(dpy);
    int evbase, errbase;
    int major = 0, minor = 0;
    int i;

    if (!XRRQueryExtension(dpy, &evbase, &errbase) ||
        !XRRQueryVersion(dpy, &major, &minor)) {
        fallback_monitor_geometry(dpy, mx, my, mw, mh);
        return 0;
    }

    if (major > 1 || (major == 1 && minor >= 5)) {
        int nmon = 0;
        XRRMonitorInfo *mons = XRRGetMonitors(dpy, root, False, &nmon);
        int match_any = -1;
        int match_manual = -1;
        int fallback_any = -1;
        int fallback_manual = -1;
        int primary_any = -1;
        int primary_manual = -1;
        int match = -1;

        if (mons != NULL) {
            for (i = 0; i < nmon; ++i) {
                int contains;

                if (mons[i].width <= 0 || mons[i].height <= 0)
                    continue;
                if (fallback_any < 0)
                    fallback_any = i;
                if (!mons[i].automatic && fallback_manual < 0)
                    fallback_manual = i;
                if (mons[i].primary) {
                    if (primary_any < 0)
                        primary_any = i;
                    if (!mons[i].automatic && primary_manual < 0)
                        primary_manual = i;
                }
                contains = (px >= mons[i].x &&
                            px < mons[i].x + mons[i].width &&
                            py >= mons[i].y &&
                            py < mons[i].y + mons[i].height);
                if (contains) {
                    if (match_any < 0)
                        match_any = i;
                    if (!mons[i].automatic && match_manual < 0)
                        match_manual = i;
                }
            }
            /* A pointer match wins even if another monitor is client-defined;
               only use the manual/primary preference when the point does not
               fall inside any reported monitor. */
            if (match_manual >= 0)
                match = match_manual;
            else if (match_any >= 0)
                match = match_any;
            else if (primary_manual >= 0)
                match = primary_manual;
            else if (fallback_manual >= 0)
                match = fallback_manual;
            else if (primary_any >= 0)
                match = primary_any;
            else
                match = fallback_any;
            if (match >= 0) {
                set_monitor_geometry(mons[match].x, mons[match].y,
                                     mons[match].width, mons[match].height,
                                     mx, my, mw, mh);
                XRRFreeMonitors(mons);
                return 1;
            }
            XRRFreeMonitors(mons);
        }
    }

    if (major == 1 && minor >= 2) {
        XRRScreenResources *res;
        int first_x = 0, first_y = 0, first_w = 0, first_h = 0;
        int have_first = 0;

        if (major == 1 && minor >= 3)
            res = XRRGetScreenResourcesCurrent(dpy, root);
        else
            res = XRRGetScreenResources(dpy, root);
        if (res != NULL) {
            for (i = 0; i < res->noutput; ++i) {
                XRROutputInfo *oinfo;
                XRRCrtcInfo *cinfo;

                oinfo = XRRGetOutputInfo(dpy, res, res->outputs[i]);
                if (oinfo == NULL)
                    continue;
                if (oinfo->connection != RR_Disconnected &&
                    oinfo->crtc != None) {
                    cinfo = XRRGetCrtcInfo(dpy, res, oinfo->crtc);
                    if (cinfo != NULL &&
                        cinfo->width > 0 && cinfo->height > 0) {
                        if (!have_first) {
                            first_x = cinfo->x;
                            first_y = cinfo->y;
                            first_w = cinfo->width;
                            first_h = cinfo->height;
                            have_first = 1;
                        }
                        if (px >= cinfo->x &&
                            px < cinfo->x + (int)cinfo->width &&
                            py >= cinfo->y &&
                            py < cinfo->y + (int)cinfo->height) {
                            set_monitor_geometry(cinfo->x, cinfo->y,
                                                 cinfo->width, cinfo->height,
                                                 mx, my, mw, mh);
                            XRRFreeCrtcInfo(cinfo);
                            XRRFreeOutputInfo(oinfo);
                            XRRFreeScreenResources(res);
                            return 1;
                        }
                    }
                    if (cinfo != NULL)
                        XRRFreeCrtcInfo(cinfo);
                }
                if (oinfo != NULL)
                    XRRFreeOutputInfo(oinfo);
            }
            if (have_first) {
                set_monitor_geometry(first_x, first_y, first_w, first_h,
                                     mx, my, mw, mh);
                XRRFreeScreenResources(res);
                return 1;
            }
            XRRFreeScreenResources(res);
        }
    }

    fallback_monitor_geometry(dpy, mx, my, mw, mh);
    return 0;
}
int
tk_monitor_at(ClientData cldata, Tcl_Interp *interp, int argc,
              const char *argv[])
{
    Tk_Window tkwin = Tk_MainWindow(interp);
    Display *dpy = Tk_Display(tkwin);
    int px, py;
    int mx, my, mw, mh;

    if (argc != 3) {
        Tcl_AppendResult(interp, "wrong # args: should be \"",
                         argv[0], " x y\"", (char *) NULL);
        return TCL_ERROR;
    }
    px = (int)strtol(argv[1], NULL, 10);
    py = (int)strtol(argv[2], NULL, 10);
    find_monitor_geometry(dpy, px, py, &mx, &my, &mw, &mh);
    xconq_set_resultf(interp, "%d %d %d %d", mx, my, mw, mh);
    return TCL_OK;
}

int
tk_pointer_monitor(ClientData cldata, Tcl_Interp *interp, int argc,
                   const char *argv[])
{
    Tk_Window tkwin = Tk_MainWindow(interp);
    Display *dpy = Tk_Display(tkwin);
    Window root = DefaultRootWindow(dpy);
    Window root_ret, child_ret;
    int root_x = 0, root_y = 0, win_x = 0, win_y = 0;
    unsigned int mask = 0;
    int mx, my, mw, mh;

    if (!XQueryPointer(dpy, root, &root_ret, &child_ret,
                       &root_x, &root_y, &win_x, &win_y, &mask)) {
        fallback_monitor_geometry(dpy, &mx, &my, &mw, &mh);
    } else {
        find_monitor_geometry(dpy, root_x, root_y, &mx, &my, &mw, &mh);
    }
    xconq_set_resultf(interp, "%d %d %d %d", mx, my, mw, mh);
    return TCL_OK;
}

#endif /* UNIX */

/* Handlers for X catastrophes attempt to do a save first. */

static int
handle_x_error (Display *dpy, XErrorEvent *evt)
{
    static int num_errors = 0;
    char buf[BUFSIZE];

    XGetErrorText(dpy, evt->error_code, buf, BUFSIZE);
    fprintf(stderr, "\nX error on display %s: %s\n", DisplayString(dpy), buf);

#if 0 	 /* This code caused the program to crash every time a Tcl dialog
	    or window had been dismissed more than 5 times. The reason is 
	    that two harmless x errors, BadWindow and BadDrawable,are 
	    generated every time Tcl uses the "wm withdraw" command. */

    if (++num_errors >= 10) {
        printf("\nX error: trying emergency save!\n");
	/* Note that if the save fails too, we're totally hosed. */
	/* (should use configurable name here) */
        write_entire_game_state("ack!.xconq");
#ifdef __cplusplus
	throw "snafu";
#else
	abort();
#endif
    }

#endif	/* End of auto-crashing code. */

    return 0;
}

static int
handle_xio_error (Display *dpy)
{
    fprintf(stderr, "\nX IO error on display %s: trying emergency save!\n",
	   DisplayString(dpy));
    write_entire_game_state("ack!.xconq");
#ifdef __cplusplus
    throw "snafu";
#else
    abort();
#endif
    return 0;
}
