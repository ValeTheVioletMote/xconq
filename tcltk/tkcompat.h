/* Compatibility shims for building the Tcl/Tk widget code against both
   Tk 8.6 and Tk 9.x.
   Copyright (C) 2026 Vale the Violet Mote.

Xconq is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.  See the file COPYING.  */

#ifndef XCONQ_TKCOMPAT_H
#define XCONQ_TKCOMPAT_H

/* Tk 9 removed the Tk_Offset convenience macro in favour of offsetof. */
#ifndef Tk_Offset
#include <stddef.h>
#define Tk_Offset(type, field) ((int) offsetof(type, field))
#endif

#include <stdarg.h>
#include <stdio.h>

/* Tcl 9 changed the Tcl_FreeProc argument from char * to void *. */
#if defined(TCL_MAJOR_VERSION) && TCL_MAJOR_VERSION >= 9
#define XCONQ_TCL_FREE_ARG void *
#else
#define XCONQ_TCL_FREE_ARG char *
#endif

/* In Tcl 9 the result Tcl_Obj is immutable, so the old idiom
   sprintf(Tcl_GetStringResult(interp), ...) leaves the result length at
   zero (and writes through a const pointer).  Format into a buffer and
   hand ownership to Tcl instead. */
static inline void
xconq_set_resultf(Tcl_Interp *interp, const char *fmt, ...)
{
    va_list ap;
    char stackbuf[256];
    int len;

    va_start(ap, fmt);
    len = vsnprintf(stackbuf, sizeof(stackbuf), fmt, ap);
    va_end(ap);
    if (len < 0)
        return;
    if (len >= (int)sizeof(stackbuf)) {
        char *buf = (char *) Tcl_Alloc((size_t) len + 1);
        va_start(ap, fmt);
        vsnprintf(buf, (size_t) len + 1, fmt, ap);
        va_end(ap);
        Tcl_SetResult(interp, buf, TCL_DYNAMIC);
    } else {
        Tcl_SetResult(interp, stackbuf, TCL_VOLATILE);
    }
}

/* Tk 9 changed Tk_ConfigureWidget to take a Tcl_Obj array (the old
   string-array entry point is gone).  The widgets here still receive
   string argv through Tcl_CreateCommand, so adapt on Tk 9 and keep the
   original call path on Tk 8.6. */
static inline int
xconq_tk_configure_widget(Tcl_Interp *interp, Tk_Window tkwin,
                          const Tk_ConfigSpec *specs, int argc, const char **argv,
                          void *widgRec, int flags)
{
#if defined(TK_MAJOR_VERSION) && TK_MAJOR_VERSION >= 9
    Tcl_Obj **objv;
    int i, result;

    if (argc < 0)
        argc = 0;
    objv = (Tcl_Obj **) Tcl_Alloc(sizeof(Tcl_Obj *) * (argc + 1));
    for (i = 0; i < argc; ++i) {
        objv[i] = Tcl_NewStringObj(argv[i], -1);
        Tcl_IncrRefCount(objv[i]);
    }
    result = Tk_ConfigureWidget(interp, tkwin, specs, (Tcl_Size) argc, objv,
                                widgRec, flags | TK_CONFIG_OBJS);
    for (i = 0; i < argc; ++i)
        Tcl_DecrRefCount(objv[i]);
    Tcl_Free((char *) objv);
    return result;
#else
    return Tk_ConfigureWidget(interp, tkwin, specs, argc,
                              (CONST84 char **) argv,
                              (char *) widgRec, flags);
#endif
}

#endif /* XCONQ_TKCOMPAT_H */
