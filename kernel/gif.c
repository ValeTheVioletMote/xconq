/* +-------------------------------------------------------------------+ */
/* | Copyright 1990, 1991, 1993, David Koblas.  (koblas@netcom.com)    | */
/* |   Permission to use, copy, modify, and distribute this software   | */
/* |   and its documentation for any purpose and without fee is hereby | */
/* |   granted, provided that the above copyright notice appear in all | */
/* |   copies and that both that copyright notice and this permission  | */
/* |   notice appear in supporting documentation.  This software is    | */
/* |   provided "as is" without express or implied warranty.           | */
/* +-------------------------------------------------------------------+ */

#include "config.h"
#include "misc.h"
#include "lisp.h"
#include "imf.h"
#include <limits.h>

/* Fake defns. */

#define PBM_TYPE 1
#define PGM_TYPE 2
#define PPM_TYPE 3

#define        MAXCOLORMAPSIZE         256

#define CM_RED         0
#define CM_GREEN       1
#define CM_BLUE                2

#define        MAX_LWZ_BITS            12
#define        MAX_GIF_PIXELS          (16u * 1024u * 1024u)
#define        LWZ_STACK_SIZE          ((1 << MAX_LWZ_BITS) * 2)

#define INTERLACE              0x40
#define LOCALCOLORMAP  0x80
#define BitSet(byte, bit)      (((byte) & (bit)) == (bit))

#define        ReadOK(file,buffer,len) (fread(buffer, len, 1, file) != 0)

#define LM_to_uint(a,b)                        (((b)<<8)|(a))

static struct {
       unsigned int    Width;
       unsigned int    Height;
       unsigned char   ColorMap[3][MAXCOLORMAPSIZE];
       unsigned int    BitPixel;
       unsigned int    ColorResolution;
       unsigned int    Background;
       unsigned int    AspectRatio;
       /*
       **
       */
       int             GrayScale;
} GifScreen;

static struct {
       int     transparent;
       int     delayTime;
       int     inputFlag;
       int     disposal;
} Gif89 = { -1, -1, -1, 0 };

int    verbose;
int    showComment;

static int ReadGIF( FILE *fd, int imageNumber, int *numcols, int *rawpal, char **rawdata );
static int ReadColorMap( FILE *fd, int number, unsigned char buffer[3][MAXCOLORMAPSIZE], int *flag );
static int DoExtension( FILE *fd, int label );
static int GetDataBlock( FILE *fd, unsigned char  *buf );
static int GetCode( FILE *fd, int code_size, int flag );
static int LWZReadByte( FILE *fd, int flag, int input_code_size );
static int ReadImage( FILE *fd, int len, int height, int gray, int interlace, int ignore, char **rawdata, int numcolors );

static int GifImageWidth = 0;
static int GifImageHeight = 0;

static int get_gif_from_file(FileImage *fimg, FILE *fp);

extern void make_pathname(const char *path, const char *name, const char *extn, char *pathbuf);

int
get_gif(FileImage *fimg)
{
    int rslt;
    char fallback[BUFSIZE];
    LibraryPath *p;
    FILE *fp;

    if (fimg == NULL || empty_string(fimg->name)
	|| !xconq_valid_filename(fimg->name))
      return FALSE;
    /* First try a sibling images dir in case we opened a game 
    file from a non-standard location. */
#ifdef MAC
    if (snprintf(fallback, sizeof(fallback), "::images:%s",
		 fimg->name) >= (int) sizeof(fallback))
      return FALSE;
#else
    if (snprintf(fallback, sizeof(fallback), "../images/%s",
		 fimg->name) >= (int) sizeof(fallback))
      return FALSE;
#endif    
    if ((fp = open_file(fallback, "rb")) != NULL) {
	rslt = get_gif_from_file(fimg, fp);
	fclose(fp);
	return rslt;
    }
    /* Then look in the standard locations. */
    for_all_library_paths(p) {
	if (!xconq_make_pathname(p->path, fimg->name, "", spbuf,
				 BUFSIZE))
	  continue;
	if ((fp = open_file(spbuf, "rb")) != NULL) {
	    rslt = get_gif_from_file(fimg, fp);
	    fclose(fp);
	    return rslt;
	}
    }    
    return FALSE;
}

int
get_gif_from_file(FileImage *fimg, FILE *fp)
{
    char *rawdata = NULL;
    int rslt, i, j, numcolors = 0, rawpal[1024];
    int blacki = -1;
    size_t total;

    if (fimg == NULL || fp == NULL)
      return FALSE;
    memset(rawpal, 0, sizeof(rawpal));
    rslt = ReadGIF(fp, 1, &numcolors, rawpal, &rawdata);
    if (rslt == 0 || rawdata == NULL
	|| numcolors < 1 || numcolors > MAXCOLORMAPSIZE
	|| GifImageWidth < 1 || GifImageWidth > SHRT_MAX
	|| GifImageHeight < 1 || GifImageHeight > SHRT_MAX) {
	free(rawdata);
	return FALSE;
    }
    total = (size_t) GifImageWidth * (size_t) GifImageHeight;
    if (total == 0 || total > MAX_GIF_PIXELS) {
	free(rawdata);
	return FALSE;
    }
    fimg->width = (short) GifImageWidth;
    fimg->height = (short) GifImageHeight;
    fimg->data_size = (int) total;
    fimg->data = rawdata;
    /* Collect the transparent colors. */
    fimg->transparent = (char *) xmalloc(12);
    fimg->transparent[0] = rawdata[0];
    for (i = 1; i < 12; ++i) {
	if ((size_t) (2 * i) >= total)
	  break;
	if (rawdata[2 * i] != fimg->transparent[0])
	  fimg->transparent[i] = rawdata[2 * i];
	else
	  break;
    }
    fimg->numtransparent = i;
    if (fimg->numtransparent > 0) {
	/* Look for black. */
	for (i = 0; i < numcolors; ++i) {
	    if (rawpal[4*i+1] == 0 && rawpal[4*i+2] == 0 && rawpal[4*i+3] == 0)
	      blacki = i;
	}
    }
    fimg->numcolors = numcolors;
    fimg->palette = (int *) xmalloc(257 * 4 * sizeof(int));
    for (i = 0; i < numcolors; ++i) {
	fimg->palette[4*i] = i;
	for (j = 1; j < 4; ++j)
	  fimg->palette[4*i+j] = rawpal[4*i+j];
    }
    return TRUE;
}

static int
ReadGIF(FILE *fd, int imageNumber, int *numcolsp, int *rawpal, char **rawdata)
{
       unsigned char   buf[16];
       unsigned char   c;
       unsigned char   localColorMap[3][MAXCOLORMAPSIZE];
       int             grayScale;
       int             useGlobalColormap;
       int             bitPixel;
       int             imageCount = 0;
       char            version[4];
       int rslt;

       *rawdata = NULL;
       *numcolsp = 0;
       GifImageWidth = GifImageHeight = 0;
       if (! ReadOK(fd,buf,6)) {
	 init_warning("error reading magic number" );
	 return FALSE;
       }

       if (strncmp((char *)buf,"GIF",3) != 0) {
	 init_warning("not a GIF file" );
	 return FALSE;
       }

       strncpy(version, (char *)buf + 3, 3);
       version[3] = '\0';

       if ((strcmp(version, "87a") != 0) && (strcmp(version, "89a") != 0)) {
	 init_warning("bad version number, not '87a' or '89a'" );
	 return FALSE;
       }

       if (! ReadOK(fd,buf,7)) {
	 init_warning("failed to read screen descriptor" );
	 return FALSE;
       }

       GifScreen.Width           = LM_to_uint(buf[0],buf[1]);
       GifScreen.Height          = LM_to_uint(buf[2],buf[3]);
       if (GifScreen.Width == 0 || GifScreen.Height == 0
	   || GifScreen.Width > SHRT_MAX || GifScreen.Height > SHRT_MAX) {
	 init_warning("bogus GIF dimensions %ux%u",
		      GifScreen.Width, GifScreen.Height);
	 return FALSE;
       }
       GifScreen.BitPixel        = 2<<(buf[4]&0x07);
       GifScreen.ColorResolution = (((buf[4]&0x70)>>3)+1);
       GifScreen.Background      = buf[5];
       GifScreen.AspectRatio     = buf[6];

       if (BitSet(buf[4], LOCALCOLORMAP)) {    /* Global Colormap */
               if (ReadColorMap(fd,GifScreen.BitPixel,GifScreen.ColorMap,
				&GifScreen.GrayScale)) {
		 init_warning("error reading global colormap" );
		 return FALSE;
	       }
       }

       if (GifScreen.AspectRatio != 0 && GifScreen.AspectRatio != 49) {
               float   r;
               r = ( (float) GifScreen.AspectRatio + 15.0 ) / 64.0;
               init_warning("warning - non-square pixels; to fix do a 'pnmscale -%cscale %g'",
			    r < 1.0 ? 'x' : 'y',
			    r < 1.0 ? 1.0 / r : r );
       }

       for (;;) {
	 if (! ReadOK(fd,&c,1)) {
	   init_warning("EOF / read error on image data" );
	   return FALSE;
	 }

               if (c == ';') {         /* GIF terminator */
                       if (imageCount < imageNumber) {
                               init_warning("only %d image%s found in file",
                                        imageCount, imageCount>1?"s":"" );
			       return FALSE;
		       }
                       return 1;
               }

               if (c == '!') {         /* Extension */
		 if (! ReadOK(fd,&c,1)) {
		   init_warning("EOF / read error on extention function code");
		   return FALSE;
		 }
		 if (!DoExtension(fd, c))
		   return FALSE;
		 continue;
               }

               if (c != ',') {         /* Not a valid start character */
		 run_warning("bogus character 0x%02x, ignoring", (int) c );
		 continue;
               }

               ++imageCount;

               if (! ReadOK(fd,buf,9)) {
		 init_warning("couldn't read left/top/width/height");
		 return FALSE;
	       }

               useGlobalColormap = ! BitSet(buf[8], LOCALCOLORMAP);

               bitPixel = 1<<((buf[8]&0x07)+1);

               if (! useGlobalColormap) {
		 if (ReadColorMap(fd, bitPixel, localColorMap, &grayScale)) {
		   init_warning("error reading local colormap" );
		   return FALSE;
		 }
		 rslt = ReadImage(fd, LM_to_uint(buf[4],buf[5]),
			   LM_to_uint(buf[6],buf[7]), 
			   grayScale,
			   BitSet(buf[8], INTERLACE),
			   imageCount != imageNumber,
			   rawdata, bitPixel);
		 if (rslt == FALSE)
		   return FALSE;
		 {
		   int i, j;
		   for (i = 0; i < 256; ++i)
		     for (j = 0; j < 3; ++j)
		       rawpal[4*i+j+1] = localColorMap[j][i] << 8;
		 }
		 *numcolsp = bitPixel;
               } else {
                 rslt = ReadImage(fd, LM_to_uint(buf[4],buf[5]),
                                 LM_to_uint(buf[6],buf[7]), 
                                 GifScreen.GrayScale,
                                 BitSet(buf[8], INTERLACE),
				 imageCount != imageNumber,
				 rawdata, GifScreen.BitPixel);
		 if (rslt == FALSE)
		   return FALSE;
		       {
			 int i, j;
			 for (i = 0; i < 256; ++i)
			   for (j = 0; j < 3; ++j)
			     rawpal[4*i+j+1] = GifScreen.ColorMap[j][i] << 8;
		       }
		       *numcolsp = GifScreen.BitPixel;
               }

       }
       return 1;
}

static int
ReadColorMap(FILE *fd, int number, unsigned char buffer[3][MAXCOLORMAPSIZE], int *pbm_format)
{
       int             i;
       unsigned char   rgb[3];
       int             flag;

       if (number < 1 || number > MAXCOLORMAPSIZE) {
	 init_warning("invalid colormap size %d", number);
	 return TRUE;
       }
       memset(buffer, 0, 3 * MAXCOLORMAPSIZE);
       flag = TRUE;

       for (i = 0; i < number; ++i) {
               if (! ReadOK(fd, rgb, sizeof(rgb))) {
                       init_warning("bad colormap" );
		       return TRUE;
	       }

               buffer[CM_RED][i] = rgb[0] ;
               buffer[CM_GREEN][i] = rgb[1] ;
               buffer[CM_BLUE][i] = rgb[2] ;

               flag &= (rgb[0] == rgb[1] && rgb[1] == rgb[2]);
       }

       if (flag)
               *pbm_format = (number == 2) ? PBM_TYPE : PGM_TYPE;
       else
               *pbm_format = PPM_TYPE;

       return FALSE;
}

static int
DoExtension(FILE *fd, int label)
{
       unsigned char   buf[257];
       const char      *str;
       int             n;

       memset(buf, 0, sizeof(buf));
       switch (label) {
       case 0x01:              /* Plain Text Extension */
               str = "Plain Text Extension";
               break;
       case 0xff:              /* Application Extension */
               str = "Application Extension";
               break;
       case 0xfe:              /* Comment Extension */
               str = "Comment Extension";
               while ((n = GetDataBlock(fd, buf)) > 0) {
		       buf[n] = '\0';
                       if (showComment)
                               run_warning("gif comment: %s", buf );
               }
	       if (n < 0)
		 return FALSE;
               return TRUE;
       case 0xf9:              /* Graphic Control Extension */
               str = "Graphic Control Extension";
               n = GetDataBlock(fd, buf);
	       if (n < 0)
		 return FALSE;
	       if (n >= 4) {
		       Gif89.disposal    = (buf[0] >> 2) & 0x7;
		       Gif89.inputFlag   = (buf[0] >> 1) & 0x1;
		       Gif89.delayTime   = LM_to_uint(buf[1],buf[2]);
		       if ((buf[0] & 0x1) != 0)
			       Gif89.transparent = buf[3];
	       }
               while ((n = GetDataBlock(fd, buf)) > 0)
                       ;
	       if (n < 0)
		 return FALSE;
               return TRUE;
       default:
               str = "UNKNOWN extension";
               break;
       }

       run_warning("got a '%s' extension", str );

       while ((n = GetDataBlock(fd, buf)) > 0)
               ;
       return n >= 0;
}

int    ZeroDataBlock = FALSE;

static int
GetDataBlock(FILE *fd, unsigned char *buf)
{
       unsigned char   count;

       if (! ReadOK(fd,&count,1)) {
               run_warning("error in getting DataBlock size" );
               return -1;
       }

       ZeroDataBlock = count == 0;

       if ((count != 0) && (! ReadOK(fd, buf, count))) {
               run_warning("error in reading DataBlock" );
               return -1;
       }

       return count;
}

static int
GetCode(FILE *fd, int code_size, int flag)
{
       static unsigned char    buf[256];
       static int              bufpos = 0, buflen = 0;
       static unsigned int     bitbuf = 0;
       static int              bitcount = 0;
       static int              done = FALSE;
       int                     count, ret;

       if (flag) {
	       bufpos = 0;
	       buflen = 0;
	       bitbuf = 0;
	       bitcount = 0;
	       done = FALSE;
	       return 0;
       }
       if (code_size < 1 || code_size > MAX_LWZ_BITS)
	 return -1;
       while (bitcount < code_size) {
	       if (bufpos >= buflen) {
		       if (done) {
			       if (bitcount > 0)
				 init_warning("ran off the end of my bits");
			       return -1;
		       }
		       count = GetDataBlock(fd, buf);
		       if (count < 0)
			 return -1;
		       if (count == 0) {
			       done = TRUE;
			       continue;
		       }
		       buflen = count;
		       bufpos = 0;
	       }
	       bitbuf |= ((unsigned int) buf[bufpos++]) << bitcount;
	       bitcount += 8;
       }
       ret = (int) (bitbuf & ((1u << code_size) - 1u));
       bitbuf >>= code_size;
       bitcount -= code_size;
       return ret;
}

static int
LWZReadByte(FILE *fd, int flag, int input_code_size)
{
       static int      fresh = FALSE;
       int             code, incode;
       static int      code_size, set_code_size;
       static int      max_code, max_code_size;
       static int      firstcode, oldcode;
       static int      clear_code, end_code;
       static int      table[2][(1<< MAX_LWZ_BITS)];
       static int      stack[LWZ_STACK_SIZE], *sp;
       int    i;

       if (flag) {
	       if (input_code_size < 2 || input_code_size > 8)
		 return -3;
               set_code_size = input_code_size;
               code_size = set_code_size+1;
               clear_code = 1 << set_code_size ;
               end_code = clear_code + 1;
               max_code_size = 2*clear_code;
               max_code = clear_code+2;

               GetCode(fd, 0, TRUE);
               
               fresh = TRUE;

               for (i = 0; i < clear_code && i < (1<<MAX_LWZ_BITS); ++i) {
                       table[0][i] = 0;
                       table[1][i] = i;
               }
               for (; i < (1<<MAX_LWZ_BITS); ++i)
                       table[0][i] = table[1][i] = 0;

               sp = stack;
               firstcode = oldcode = -1;

               return 0;
       } else if (fresh) {
               fresh = FALSE;
               do {
                       code = GetCode(fd, code_size, FALSE);
               } while (code == clear_code);
               if (code < 0)
		 return code;
               if (code == end_code)
		 return -2;
               if (code >= clear_code)
		 return -3;
               firstcode = oldcode = code;
               return firstcode;
       }

       if (sp > stack)
               return *--sp;

       while ((code = GetCode(fd, code_size, FALSE)) >= 0) {
               if (code == clear_code) {
                       for (i = 0; i < clear_code && i < (1<<MAX_LWZ_BITS); ++i) {
                               table[0][i] = 0;
                               table[1][i] = i;
                       }
                       for (; i < (1<<MAX_LWZ_BITS); ++i)
                               table[0][i] = table[1][i] = 0;
                       code_size = set_code_size+1;
                       max_code_size = 2*clear_code;
                       max_code = clear_code+2;
                       sp = stack;
                       do {
                               code = GetCode(fd, code_size, FALSE);
                       } while (code == clear_code);
                       if (code < 0)
                               return code;
                       if (code == end_code)
                               return -2;
                       if (code >= clear_code)
                               return -3;
                       firstcode = oldcode = code;
                       return firstcode;
               } else if (code == end_code) {
                       int             count;
                       unsigned char   buf[260];

                       if (ZeroDataBlock)
                               return -2;

                       while ((count = GetDataBlock(fd, buf)) > 0)
                               ;

                       if (count < 0)
                               return -3;
                       if (count != 0)
                               run_warning("missing EOD in data stream (common occurence)");
                       return -2;
               }

               if (code >= (1<<MAX_LWZ_BITS))
                       return -3;
               incode = code;

               if (code >= max_code) {
                       if (code > max_code || oldcode < 0 || oldcode >= max_code)
                               return -3;
                       if (sp >= stack + LWZ_STACK_SIZE)
                               return -3;
                       *sp++ = firstcode;
                       code = oldcode;
               }

               while (code >= clear_code) {
                       if (code >= max_code || code >= (1<<MAX_LWZ_BITS))
                               return -3;
                       if (sp >= stack + LWZ_STACK_SIZE)
                               return -3;
                       *sp++ = table[1][code];
                       if (code == table[0][code]) {
			 init_warning("circular table entry BIG ERROR");
			 return -3;
		       }
                       code = table[0][code];
               }
               if (code < 0 || code >= clear_code)
                       return -3;

               if (sp >= stack + LWZ_STACK_SIZE)
                       return -3;
               *sp++ = firstcode = table[1][code];

               if (max_code < (1<<MAX_LWZ_BITS)) {
                       table[0][max_code] = oldcode;
                       table[1][max_code] = firstcode;
                       ++max_code;
                       if ((max_code >= max_code_size) &&
                               (max_code_size < (1<<MAX_LWZ_BITS))) {
                               max_code_size *= 2;
                               ++code_size;
                       }
               }

               oldcode = incode;

               if (sp > stack)
                       return *--sp;
       }
       return code;
}

static int
ReadImage(FILE *fd, int len, int height, int pbm_format, int interlace, int ignore, char **rawdata, int numcolors)
{
       unsigned char   c;      
       int             v;
       int             xpos = 0, ypos = 0, pass = 0;
       size_t          total, written = 0;
       char *image = NULL;
       static const int il_start[4] = { 0, 4, 2, 1 };
       static const int il_step[4] = { 8, 8, 4, 2 };

       if (len < 1 || height < 1 || len > SHRT_MAX || height > SHRT_MAX) {
	 init_warning("bogus GIF image dimensions %dx%d", len, height);
	 return FALSE;
       }
       total = (size_t) len * (size_t) height;
       if (total == 0 || total > MAX_GIF_PIXELS) {
	 init_warning("GIF image too large %dx%d", len, height);
	 return FALSE;
       }
       /*
       **  Initialize the Compression routines
       */
       if (! ReadOK(fd,&c,1)) {
	 init_warning("EOF / read error on image data" );
	 return FALSE;
       }

       if (c < 2 || c > 8 || LWZReadByte(fd, TRUE, c) < 0) {
	 init_warning("error reading image" );
	 return FALSE;
       }

       /*
       **  If this is an "uninteresting picture" ignore it.
       */
       if (ignore) {
               if (verbose)
                       run_warning("skipping image..." );

               while ((v = LWZReadByte(fd, FALSE, c)) >= 0)
                       ;
	       if (v == -3)
		 return FALSE;
               return TRUE;
       }

       image = (char *)malloc(total);
       if (image == NULL) {
	 init_warning("could not allocate memory for GIF image");
	 return FALSE;
       }
       memset(image, 0, total);

       if (verbose)
               run_warning("reading %d by %d%s GIF image",
                       len, height, interlace ? " interlaced" : "" );

       if (interlace) {
	       pass = 0;
	       ypos = il_start[0];
       }
       while ((v = LWZReadByte(fd,FALSE,c)) >= 0 ) {
	 if (written >= total || xpos < 0 || xpos >= len
	     || ypos < 0 || ypos >= height) {
	     init_warning("too much input data, ignoring extra...");
	     break;
	 }
	 if (v >= numcolors) {
	     init_warning("GIF pixel value %d out of palette range", v);
	     free(image);
	     return FALSE;
	 }
	 image[(size_t) ypos * (size_t) len + (size_t) xpos] = (char) v;
	 ++written;

               ++xpos;
               if (xpos == len) {
                       xpos = 0;
                       if (interlace) {
			       ypos += il_step[pass];
			       while (ypos >= height && pass < 3) {
				       ++pass;
				       ypos = il_start[pass];
			       }
                       } else {
                               ++ypos;
                       }
               }
       }

       if (v == -3) {
	 init_warning("error decoding GIF image");
	 free(image);
	 return FALSE;
       }
       if (written < total) {
	 init_warning("truncated GIF image data");
	 free(image);
	 return FALSE;
       }

       GifImageWidth = len;
       GifImageHeight = height;
       *rawdata = image;
       return TRUE;
}
