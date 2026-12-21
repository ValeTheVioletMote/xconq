/* Unix-specific code for Xconq kernel.
   Copyright (C) 1987-1989, 1991-1997, 1999 Stanley T. Shebs.

Xconq is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.  See the file COPYING.  */

/* Unix interface stuff.  Do NOT attempt to use this file in a non-Unix
   system, not even an ANSI one! */

/* Also note that this file does not include all Xconq .h files, since
   it may be used with auxiliary programs. */

#include "config.h"
#include "misc.h"
#include "dir.h"
#include "lisp.h"
#include "module.h"
#include "system.h"

#include <sys/stat.h>
#include <signal.h>
#include <unistd.h>
#include <pwd.h>
#include <errno.h>
#include <fcntl.h>

/* (should not include these anymore?) */
#include <sys/file.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <sys/ioctl.h>

/* Default names for places in Unix. */

#ifndef XCONQDATA
#define XCONQDATA ".."
#endif

#ifndef XCONQLIB
#define XCONQLIB "lib"
#endif

#ifndef XCONQIMAGES
#define XCONQIMAGES "images"
#endif

#ifndef XCONQSCORES
#define XCONQSCORES "scores"
#endif

uid_t games_uid;

#if 1 /* POSIX */
static void stop_handler(int sig);
static void crash_handler(int sig);
static void hup_handler(int sig);
#else /* BSD etc? */
static void stop_handler(int sig, int code, struct sigcontext *scp, char *addr);
static void crash_handler(int sig, int code, struct sigcontext *scp, char *addr);
static void hup_handler(int sig, int code, struct sigcontext *scp, char *addr);
#endif

static int is_directory(const char *path);

static char *score_file_pathname(const char *name);

/* Is the given path a directory? */
static int 
is_directory(const char *path)
{
    struct stat fsent;

    memset(&fsent, 0, sizeof(struct stat));
    if (-1 != stat((const char *)path, &fsent)) {
	if (S_ISDIR(fsent.st_mode))
	  return TRUE;
    }
    return FALSE;
}

char *
default_library_pathname(void)
{
    char *name = NULL;
    int i = 0;
    int found = FALSE;
    const char *abspaths [] = {
	"/usr/share/xconq/lib", "/usr/local/share/xconq/lib", 
	"/opt/share/xconq/lib", "/opt/local/share/xconq/lib", 
	"/usr/local/xconq/lib", "/opt/local/xconq/lib", 
	"/usr/local/xconq/share/lib", "/opt/local/xconq/share/lib", NULL
    };
    const char *relpaths [] = {
	"../share/xconq/lib", "xconq/lib", "../../xconq/lib", NULL
    };

    {
	size_t namesz = strlen(XCONQDATA) + strlen(XCONQLIB) + 3;
	name = (char *)xmalloc(namesz);
	if (!xconq_make_pathname(XCONQDATA, XCONQLIB, NULL, name, namesz))
	  name[0] = '\0';
    }
    if (is_directory(name))
      found = TRUE;
    else
      free(name);
    for (i = 0; abspaths[i] && !found; ++i) {
	if (is_directory(abspaths[i])) {
	    name = copy_string(abspaths[i]);
	    found = TRUE;
	}
    }
    for (i = 0; relpaths[i] && !found; ++i) {
	if (is_directory(relpaths[i])) {
	    name = copy_string(relpaths[i]);
	    found = TRUE;
	}
    }
    if (!found)
      name = copy_string(".");
    return name;
}

char *
default_images_pathname(char *libpath)
{
    char *name = NULL;
    int i = 0;
    int found = FALSE;
    const char *abspaths [] = {
	"/usr/share/xconq/images", "/usr/local/share/xconq/images", 
	"/opt/share/xconq/images", "/opt/local/share/xconq/images", 
	"/usr/local/xconq/images", "/opt/local/xconq/images", 
	"/usr/local/xconq/share/images", "/opt/local/xconq/share/images", NULL
    };
    const char *relpaths [] = {
	"../share/xconq/images", "xconq/images", "../../xconq/images", NULL
    };

    if (libpath == NULL)
      libpath = default_library_pathname();
    {
	size_t namesz = strlen(libpath) + strlen(XCONQIMAGES) + 6;
	name = (char *)xmalloc(namesz);
	if (snprintf(name, namesz, "%s/../%s", libpath, XCONQIMAGES) >= (int) namesz)
	  name[0] = '\0';
    }
    if (is_directory(name))
      found = TRUE;
    else
      free(name);
    for (i = 0; abspaths[i] && !found; ++i) {
	if (is_directory(abspaths[i])) {
	    name = copy_string(abspaths[i]);
	    found = TRUE;
	}
    }
    for (i = 0; relpaths[i] && !found; ++i) {
	if (is_directory(relpaths[i])) {
	    name = copy_string(relpaths[i]);
	    found = TRUE;
	}
    }
    if (!found)
      name = copy_string(".");
    return name;
}

char *
news_filename(void)
{
    /* (should search in library list) */
    if (xconq_libs != NULL) {
	xconq_make_pathname(xconq_libs->path, NEWSFILE, "", spbuf, BUFSIZE);
    } else {
	snprintf(spbuf, BUFSIZE, "%s", NEWSFILE);
    }
    return spbuf;
}

void
save_game(const char *fname)
{
    const char *fullname;
    
    fullname = game_filename(NULL, fname);
    write_entire_game_state(fullname);
    free((void *) fullname);
}

static char *homedir;

char *
game_homedir(void)
{
    char *str;
    struct passwd *pwd;

    if (homedir != NULL)
      return homedir;
    if ((str = getenv("XCONQHOME")) != NULL) {
	homedir = copy_string(str);
    } else if ((str = getenv("HOME")) != NULL) {
	homedir = (char *)xmalloc(strlen(str) + strlen("/.xconq") + 1);
	snprintf(homedir, strlen(str) + strlen("/.xconq") + 1,
		 "%s/.xconq", str);
    } else if ((pwd = getpwuid(getuid())) != NULL) {
	homedir = (char *)xmalloc(strlen(pwd->pw_dir) + strlen("/.xconq") + 1);
	snprintf(homedir, strlen(pwd->pw_dir) + strlen("/.xconq") + 1,
		 "%s/.xconq", pwd->pw_dir);
    } else {
	homedir = copy_string(".");
    }
    /* Try to ensure that the directory exists. */
    if (access(homedir, F_OK) != 0) {
	mkdir(homedir, 0755);
	/* (should warn of problems) */
    }
    return homedir;
}

char *
game_filename(const char *namevar, const char* defaultname)
{
    char *str, *home;

    if (namevar && (str = getenv(namevar)) != NULL && *str) {
	return copy_string(str);
    }
    if (defaultname == NULL)
      defaultname = "";
    home = game_homedir();
    {
	size_t sz = strlen(home) + 1 + strlen(defaultname) + 1;
	str = (char *)xmalloc(sz);
	snprintf(str, sz, "%s/%s", home, defaultname);
    }
    return str;
}

/* This wrapper replaces fopen everywhere in the kernel. On the mac
   side it does unix-to-mac linefeed conversion if necessary. Here it
   does absolutely nothing. */

FILE *
open_file(const char *filename, const char *mode)
{
    return fopen(filename, mode);
}

FILE *
open_library_file(const char *filename)
{
    char fullnamebuf[PATH_SIZE];
    LibraryPath *p;
    FILE *fp = NULL;

    if (empty_string(filename))
      return NULL;
    fp = open_file(filename, "r");
    if (fp != NULL) {
	return fp;
    }
    for_all_library_paths(p) {
	/* Generate library pathname. */
	if (!xconq_make_pathname(p->path, filename, NULL,
				  fullnamebuf, sizeof(fullnamebuf)))
	  continue;
	fp = open_file(fullnamebuf, "r");
	if (fp != NULL) {
	    return fp;
	}
    }
    return NULL;
}

FILE *
open_scorefile_for_reading(const char *name)
{
    FILE *fp;
    char *path;

    if (!xconq_valid_filename(name)) {
	run_warning("Invalid scorefile name \"%s\", ignoring",
		    (name ? name : "(null)"));
	return NULL;
    }
    path = score_file_pathname(name);
    if (path == NULL)
      return NULL;
    fp = open_file(path, "r");
    return fp;
}

FILE *
open_scorefile_for_writing(const char *name)
{
    FILE *fp;
    char *path;

    if (!xconq_valid_filename(name)) {
	run_warning("Invalid scorefile name \"%s\", ignoring",
		    (name ? name : "(null)"));
	return NULL;
    }
    path = score_file_pathname(name);
    if (path == NULL)
      return NULL;
    /* The scorefile is only writable by the owner of the Xconq
       executable, but we normally run as the user, so switch over
       before writing. */
    if (setuid(games_uid) != 0) {
	perror("setuid");
    }
    fp = open_file(path, "a");
    return fp;
}

void
close_scorefile_for_writing(FILE *fp)
{
    fclose(fp);
    /* Reset the uid back to the user who started the game. */
    if (setuid(getuid()) != 0) {
	perror("setuid");
    }
}

/* Given the name of a scorefile, return a complete path to it,
   accounting for env vars etc. */

static char *
score_file_pathname(const char *name)
{
    static char *scorenamebuf;
    static char *scorepathbuf;
    char *scorepath = NULL, *gamehomepath = NULL, *dirpathbuf = NULL;
    int i = 0;
    int found = FALSE, da_scorepath = FALSE;
    const char *abspaths [] = {
	"/var/lib/games/xconq", "/var/lib/xconq", 
	"/var/lib/games/xconq/scores", "/var/lib/xconq/scores", 
	"/usr/share/xconq/scores", NULL
    };
    const char *ghrelpaths [] = {
	"scores", "../xconq", "../xconq/scores", "../Xconq", 
	"../Xconq/scores", ".", NULL
    };

    if (scorepathbuf == NULL) {
	/* See if the environment provides a scores directory. */
	scorepath = getenv("XCONQ_SCORES");
	/* If the environment does not provide a scores directory, then 
	   try using the compiled in one. */
	if (empty_string(scorepath)) {
	  scorepath = XCONQSCORES;
	  da_scorepath = FALSE;
	}
	if (is_directory(scorepath))
	  found = TRUE;
	/* If the compiled in scores directory is not present, then start 
	   looking elsewhere. */
	/* Absolute paths. */
	for (i = 0; abspaths[i] && !found; ++i) {
	    if (is_directory(abspaths[i])) {
	        scorepath = (char *) abspaths[i];
		found = TRUE;
	    }
	}
	/* Paths relative to the game home dir. */
	gamehomepath = game_homedir();
	for (i = 0; ghrelpaths[i] && !found; ++i) {
	    size_t sz = strlen(gamehomepath) + 1 + strlen(ghrelpaths[i]) + 2;
	    dirpathbuf = (char *)xmalloc(sz);
	    if (xconq_make_pathname(gamehomepath, ghrelpaths[i], NULL,
				    dirpathbuf, sz)
		&& is_directory(dirpathbuf)) {
		scorepath = dirpathbuf;
		da_scorepath = TRUE;
		found = TRUE;
		break;
	    }
	    free(dirpathbuf);
	    dirpathbuf = NULL;
	}
	/* If we can find nowhere suitable, then try to create a new 
	   scores directory. If that fails, then just give the caller 
	   something, and return. */
	if (!found) {
	    size_t sz = strlen(gamehomepath) + 1 + strlen("scores") + 2;
	    dirpathbuf = (char *)xmalloc(sz);
	    if (xconq_make_pathname(gamehomepath, "scores", NULL,
				    dirpathbuf, sz)
		&& !is_directory(dirpathbuf)) {
		if (access(gamehomepath, X_OK|W_OK) == 0)
		  mkdir(dirpathbuf, 0755);
		scorepath = dirpathbuf;
		da_scorepath = TRUE;
	    } else {
	        scorepath = (char *) "scores";
		da_scorepath = FALSE;
	    }
	}
	scorepathbuf = copy_string(scorepath);
	if (da_scorepath && dirpathbuf != NULL)
	  free(dirpathbuf);
    }
    /* Rebuild the full path if it is absent or the requested name changed. */
    if (scorenamebuf == NULL || name == NULL) {
	size_t sz = strlen(scorepathbuf) + 1 + strlen(name ? name : "") + 2;
	char *newbuf = (char *)xmalloc(sz);
	if (!xconq_make_pathname(scorepathbuf, name ? name : "", NULL,
				 newbuf, sz)) {
	    free(newbuf);
	    return NULL;
	}
	free(scorenamebuf);
	scorenamebuf = newbuf;
    } else {
	/* The cache is sufficient only if the cached path has the same
	   basename; recompute whenever a different name is requested. */
	const char *cachedbase = strrchr(scorenamebuf, '/');
	cachedbase = (cachedbase ? cachedbase + 1 : scorenamebuf);
	if (strcmp(cachedbase, name) != 0) {
	    size_t sz = strlen(scorepathbuf) + 1 + strlen(name) + 2;
	    char *newbuf = (char *)xmalloc(sz);
	    if (!xconq_make_pathname(scorepathbuf, name, NULL,
				     newbuf, sz)) {
		free(newbuf);
		return NULL;
	    }
	    free(scorenamebuf);
	    scorenamebuf = newbuf;
	}
    }
    return scorenamebuf;
}

/* Take directory path PATH, filename NAME, and extension EXTN and
   make a pathname along the lines of PATH/NAME.EXTN.
   Put the result in PATHBUF, which must point to storage of at
   least BUFSIZE bytes. */
/* Future direction: would like to change the interface to return a
   freshly malloc'd array rather than all this BUFSIZE baloney. */
void
make_pathname(const char *path, const char *name, const char *extn, char *pathbuf)
{
    if (!xconq_make_pathname(path, name, extn, pathbuf, BUFSIZE))
      pathbuf[0] = '\0';
}

/* Remove a given file. */

int
remove_file(char *fname)
{
    unlink(fname);
    /* (should return real outcome) */
    return TRUE;
}

/* Default behavior on explicit kill. */

static void
#if 1
stop_handler(int sig)
#else
stop_handler(int sig, int code, struct sigcontext *scp, char *addr)
#endif
{
    /* (should try to tell other programs of departure?) */
    close_displays();
    exit(1);
}

/* This routine attempts to save the state before dying. */

static void
#if 1
crash_handler(int sig)
#else
crash_handler(int sig, int code, struct sigcontext *scp, char *addr)
#endif
{
    static int already_been_here = FALSE;

    if (!already_been_here) {
	already_been_here = TRUE;
	close_displays();  
	printf("Fatal error encountered. Signal %d\n", sig);
#if 0
	printf(" code %d\n", code);
#endif
	printf("\n");
	write_entire_game_state(error_save_filename());
    }
#ifdef __cplusplus
    throw "snafu";
#else
    abort();
#endif
}

/* Accidental disconnection saves state. */

static void
#if 1
hup_handler(int sig)
#else
hup_handler(int sig, int code, struct sigcontext *scp, char *addr)
#endif
{
    static int already_been_here = FALSE;

    if (!already_been_here) {
	already_been_here = TRUE;
	close_displays();
	printf("Somebody was disconnected, saving the game.\n");
	write_entire_game_state(error_save_filename());
    }
#ifdef __cplusplus
    throw "snafu";
#else
    abort();
#endif
}

const char *
error_save_filename(void)
{
    /* No need to cache name, will only get requested once. */
    return game_filename("XCONQERRORFILE", ERRORFILE);
}

void
init_signal_handlers(void)
{
    signal(SIGINT, stop_handler);
    if (0 /* don't accidently quit */ && !Debug) {
	signal(SIGINT, SIG_IGN);
    } else {
	signal(SIGINT, SIG_DFL);
/*	signal(SIGINT, crash_handler);  */
    }
    signal(SIGHUP, hup_handler);
    signal(SIGSEGV, crash_handler);
    signal(SIGFPE, crash_handler);
    signal(SIGILL, crash_handler);
    signal(SIGINT, crash_handler);
    signal(SIGQUIT, crash_handler);
    signal(SIGTERM, crash_handler);
    /* The following signals may not be available everywhere. */
#ifdef SIGBUS
    signal(SIGBUS, crash_handler);
#endif /* SIGBUS */
#ifdef SIGSYS
    signal(SIGSYS, crash_handler);
#endif /* SIGSYS */
}

struct timeval reallasttime = { 0, 0 };

struct timeval realcurtime;

int
n_seconds_elapsed(int n)
{
    gettimeofday(&realcurtime, NULL);
    if (realcurtime.tv_sec > (reallasttime.tv_sec + (n - 1))) {
	reallasttime = realcurtime;
	return TRUE;
    } else {
	return FALSE;
    }
}

/* Returns true if n milliseconds have passed since the time was recorded
   via record_ms(). */

struct timeval reallastmstime = { 0, 0 };

int
n_ms_elapsed(int n)
{
    int interval;
    struct timeval tmprealtime;

    gettimeofday(&tmprealtime, NULL);
    interval =
      (tmprealtime.tv_sec - reallastmstime.tv_sec) * 1000
	+ (tmprealtime.tv_usec - reallastmstime.tv_usec) / 1000;
    return (interval > n);
}

/* Record the current time of day. */

void
record_ms(void)
{
    gettimeofday(&reallastmstime, NULL);
}
