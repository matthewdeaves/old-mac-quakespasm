/*
Copyright (C) 1996-2001 Id Software, Inc.
Copyright (C) 2002-2005 John Fitzgibbons and others
Copyright (C) 2007-2008 Kristian Duske
Copyright (C) 2010-2014 QuakeSpasm developers

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.

*/

#include "arch_def.h"
#include "quakedef.h"

#include <sys/types.h>
#include <errno.h>
#include <unistd.h>
#if defined(PLATFORM_OSX) || defined(PLATFORM_HAIKU)
#include <libgen.h>	/* dirname() and basename() */
#endif
#include <sys/stat.h>
#include <sys/time.h>
#include <fcntl.h>
#ifdef DO_USERDIRS
#include <pwd.h>
#endif

#if defined(SDL_FRAMEWORK) || defined(NO_SDL_CONFIG)
#if defined(USE_SDL2)
#include <SDL2/SDL.h>
#else
#include <SDL/SDL.h>
#endif
#else
#include "SDL.h"
#endif


qboolean		isDedicated;
cvar_t		sys_throttle = {"sys_throttle", "0.02", CVAR_ARCHIVE};

#define	MAX_HANDLES		32	/* johnfitz -- was 10 */
static FILE		*sys_handles[MAX_HANDLES];
static qboolean		stdinIsATTY;	/* from ioquake3 source */
static qboolean		stdinReadable;	/* tty OR a pipe/FIFO we can actually read */


static int findhandle (void)
{
	int i;

	for (i = 1; i < MAX_HANDLES; i++)
	{
		if (!sys_handles[i])
			return i;
	}
	Sys_Error ("out of handles");
	return -1;
}

long Sys_filelength (FILE *f)
{
	long		pos, end;

	pos = ftell (f);
	fseek (f, 0, SEEK_END);
	end = ftell (f);
	fseek (f, pos, SEEK_SET);

	return end;
}

int Sys_FileOpenRead (const char *path, int *hndl)
{
	FILE	*f;
	int	i, retval;

	i = findhandle ();
	f = fopen(path, "rb");

	if (!f)
	{
		*hndl = -1;
		retval = -1;
	}
	else
	{
		sys_handles[i] = f;
		*hndl = i;
		retval = Sys_filelength(f);
	}

	return retval;
}

int Sys_FileOpenWrite (const char *path)
{
	FILE	*f;
	int		i;

	i = findhandle ();
	f = fopen(path, "wb");

	if (!f)
		Sys_Error ("Error opening %s: %s", path, strerror(errno));

	sys_handles[i] = f;
	return i;
}

void Sys_FileClose (int handle)
{
	fclose (sys_handles[handle]);
	sys_handles[handle] = NULL;
}

void Sys_FileSeek (int handle, int position)
{
	fseek (sys_handles[handle], position, SEEK_SET);
}

int Sys_FileRead (int handle, void *dest, int count)
{
	return fread (dest, 1, count, sys_handles[handle]);
}

int Sys_FileWrite (int handle, const void *data, int count)
{
	return fwrite (data, 1, count, sys_handles[handle]);
}

int Sys_FileType (const char *path)
{
	/*
	if (access(path, R_OK) == -1)
		return 0;
	*/
	struct stat	st;

	if (stat(path, &st) != 0)
		return FS_ENT_NONE;
	if (S_ISDIR(st.st_mode))
		return FS_ENT_DIRECTORY;
	if (S_ISREG(st.st_mode))
		return FS_ENT_FILE;

	return FS_ENT_NONE;
}


#if defined(__linux__) || defined(__sun) || defined(sun) || defined(_AIX)
static int Sys_NumCPUs (void)
{
	int numcpus = sysconf(_SC_NPROCESSORS_ONLN);
	return (numcpus < 1) ? 1 : numcpus;
}

#elif defined(PLATFORM_OSX)
#include <sys/sysctl.h>
#if !defined(HW_AVAILCPU)	/* using an ancient SDK? */
#define HW_AVAILCPU		25	/* needs >= 10.2 */
#endif
static int Sys_NumCPUs (void)
{
	int numcpus;
	int mib[2];
	size_t len;

#if defined(_SC_NPROCESSORS_ONLN)	/* needs >= 10.5 */
	numcpus = sysconf(_SC_NPROCESSORS_ONLN);
	if (numcpus != -1)
		return (numcpus < 1) ? 1 : numcpus;
#endif
	len = sizeof(numcpus);
	mib[0] = CTL_HW;
	mib[1] = HW_AVAILCPU;
	sysctl(mib, 2, &numcpus, &len, NULL, 0);
	if (sysctl(mib, 2, &numcpus, &len, NULL, 0) == -1)
	{
		mib[1] = HW_NCPU;
		if (sysctl(mib, 2, &numcpus, &len, NULL, 0) == -1)
			return 1;
	}
	return (numcpus < 1) ? 1 : numcpus;
}

#elif defined(__sgi) || defined(sgi) || defined(__sgi__) /* IRIX */
static int Sys_NumCPUs (void)
{
	int numcpus = sysconf(_SC_NPROC_ONLN);
	if (numcpus < 1)
		numcpus = 1;
	return numcpus;
}

#elif defined(PLATFORM_BSD)
#include <sys/sysctl.h>
static int Sys_NumCPUs (void)
{
	int numcpus;
	int mib[2];
	size_t len;

#if defined(_SC_NPROCESSORS_ONLN)
	numcpus = sysconf(_SC_NPROCESSORS_ONLN);
	if (numcpus != -1)
		return (numcpus < 1) ? 1 : numcpus;
#endif
	len = sizeof(numcpus);
	mib[0] = CTL_HW;
	mib[1] = HW_NCPU;
	if (sysctl(mib, 2, &numcpus, &len, NULL, 0) == -1)
		return 1;
	return (numcpus < 1) ? 1 : numcpus;
}

#elif defined(__hpux) || defined(__hpux__) || defined(_hpux)
#include <sys/mpctl.h>
static int Sys_NumCPUs (void)
{
	int numcpus = mpctl(MPC_GETNUMSPUS, NULL, NULL);
	return numcpus;
}

#else /* unknown OS */
static int Sys_NumCPUs (void)
{
	return -2;
}
#endif

static char	cwd[MAX_OSPATH];
#ifdef DO_USERDIRS
static char	userdir[MAX_OSPATH];
#ifdef PLATFORM_OSX
#define SYS_USERDIR	"Library/Application Support/QuakeSpasm"
#elif defined(PLATFORM_HAIKU)
#define SYS_USERDIR	"QuakeSpasm"
#else
#define SYS_USERDIR	".quakespasm"
#endif

static qboolean Sys_GetUserdirArgs (int argc, char **argv, char *dst, size_t dstsize)
{
	int i = 1;
	for (; i < argc - 1; ++i)
	{
		if (strcmp(argv[i], "-userdir") == 0)
		{
			char *p = dst;
			const char * arg = argv[i + 1];
			const int n = (int)strlen(arg);
			if (n < 1) Sys_Error("Bad argument to -userdir");
			if (q_strlcpy(dst, arg, dstsize) >= dstsize)
				Sys_Error ("Insufficient array size for userspace directory");
			if (dst[n - 1] == '/') dst[n - 1] = 0;
			if (*p == '/') p++;
			for (; *p; p++) {
				const char c = *p;
				if (c == '/') {
					*p = 0;
					Sys_mkdir (dst);
					*p = c;
				}
			}
			return true;
		}
	}
	return false;
}

#ifdef PLATFORM_HAIKU
#include <FindDirectory.h>
#include <fs_info.h>

static void Sys_GetUserdir (int argc, char **argv, char *dst, size_t dstsize)
{
	dev_t volume = dev_for_path("/boot");
	char buffer[B_PATH_NAME_LENGTH];
	status_t result;

	if (Sys_GetUserdirArgs(argc, argv, dst, dstsize))
		return;

	result = find_directory(B_USER_NONPACKAGED_DATA_DIRECTORY, volume, false, buffer, sizeof(buffer));
	if (result != B_OK)
		Sys_Error ("Couldn't determine userspace directory");

	q_snprintf (dst, dstsize, "%s/%s", buffer, SYS_USERDIR);
}
#else
static void Sys_GetUserdir (int argc, char **argv, char *dst, size_t dstsize)
{
	size_t		n;
	const char	*home_dir = NULL;
	struct passwd	*pwent;

	if (Sys_GetUserdirArgs(argc, argv, dst, dstsize))
		return;

	pwent = getpwuid( getuid() );
	if (pwent == NULL)
		perror("getpwuid");
	else
		home_dir = pwent->pw_dir;
	if (home_dir == NULL)
		home_dir = getenv("HOME");
	if (home_dir == NULL)
		Sys_Error ("Couldn't determine userspace directory");

/* what would be a maximum path for a file in the user's directory...
 * $HOME/SYS_USERDIR/game_dir/dirname1/dirname2/dirname3/filename.ext
 * still fits in the MAX_OSPATH == 256 definition, but just in case :
 */
	n = strlen(home_dir) + strlen(SYS_USERDIR) + 50;
	if (n >= dstsize)
		Sys_Error ("Insufficient array size for userspace directory");

	q_snprintf (dst, dstsize, "%s/%s", home_dir, SYS_USERDIR);
}
#endif	/* PLATFORM_HAIKU */
#endif	/* DO_USERDIRS */

#ifdef PLATFORM_OSX
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>

/* Gatekeeper App Translocation (macOS 10.12+): a quarantined .app that Finder
 * has not moved on its own is run from a random read-only mount,
 * /private/var/folders/.../AppTranslocation/<uuid>/d/Quakespasm.app, which
 * holds the .app and nothing else. Every release DMG ships a Quakespasm FOLDER
 * (app + quakespasm.pak + id1/), so the app is always translocated until the
 * quarantine flag is cleared, the basedir lands in that mount, and the engine
 * dies with "couldn't load gfx.wad". MacOSX/AppController.m resolved this for
 * its chdir only (issue #35); the basedir below comes from argv[0], and the
 * arm64 slice has no launcher at all, so the fix has to live here.
 *
 * SecTranslocateIsTranslocatedURL / SecTranslocateCreateOriginalPathForURL
 * (Security.framework, 10.12+) map the mount back to the real location. They
 * are looked up with dlsym, never linked: the G3/G4/G5 and Lion slices build
 * against SDKs that predate them, and on those OSes nothing is translocated,
 * so dlsym returns NULL and this is a no-op. CFErrorRef is spelled void* for
 * the same reason (it postdates the 10.3.9 SDK).
 *
 * Returns true and fills `out` only when `path` was translocated and resolved. */
static qboolean OSX_Untranslocate (const char *path, char *out, size_t outsize)
{
	typedef Boolean (*is_t) (CFURLRef, Boolean *, void *);
	typedef CFURLRef (*orig_t) (CFURLRef, void *);
	void		*sec;
	is_t		is_translocated;
	orig_t		create_original;
	CFURLRef	url, original;
	Boolean		translocated = false;
	qboolean	ok = false;

	if (!strstr(path, "/AppTranslocation/"))
		return false;
	sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
	if (!sec)
		return false;
	is_translocated = (is_t) dlsym(sec, "SecTranslocateIsTranslocatedURL");
	create_original = (orig_t) dlsym(sec, "SecTranslocateCreateOriginalPathForURL");
	url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), true);
	if (url && is_translocated && create_original &&
	    is_translocated(url, &translocated, NULL) && translocated)
	{
		original = create_original(url, NULL);
		if (original)
		{
			ok = CFURLGetFileSystemRepresentation(original, true, (UInt8 *)out, outsize) ? true : false;
			CFRelease(original);
		}
	}
	if (url)
		CFRelease(url);
	dlclose(sec);
	return ok;
}

/* Basedir still inside a translocation mount (resolution failed): try the two
 * other places a player may have put the game, then give up and let the
 * gfx.wad error (wad.c) explain what to do. */
static void OSX_FixTranslocatedBasedir (char *dst, size_t dstsize)
{
	static const char *const fallbacks[] = {
		"%s/Library/Application Support/Quakespasm",
		"/Applications/Quakespasm",
	};
	char	cand[MAX_OSPATH], probe[MAX_OSPATH];
	const char *home = getenv("HOME");
	struct stat st;
	size_t	i;

	if (!strstr(dst, "/AppTranslocation/"))
		return;
	for (i = 0; i < sizeof(fallbacks) / sizeof(fallbacks[0]); i++)
	{
		q_snprintf(cand, sizeof(cand), fallbacks[i], home ? home : "");
		q_snprintf(probe, sizeof(probe), "%s/" GAMENAME "/pak0.pak", cand);
		if (stat(probe, &st) == 0)
		{
			printf("App Translocation: using %s\n", cand);
			q_strlcpy(dst, cand, dstsize);
			return;
		}
	}
	printf("App Translocation: could not find the real game folder; "
	       "run \"Fix Launch Problems.command\" or move the Quakespasm folder\n");
}

static char *OSX_StripAppBundle (char *dir)
{ /* based on the ioquake3 project at icculus.org. */
	static char	osx_path[MAX_OSPATH];

	q_strlcpy (osx_path, dir, sizeof(osx_path));
	if (strcmp(basename(osx_path), "MacOS"))
		return dir;
	q_strlcpy (osx_path, dirname(osx_path), sizeof(osx_path));
	if (strcmp(basename(osx_path), "Contents"))
		return dir;
	q_strlcpy (osx_path, dirname(osx_path), sizeof(osx_path));
	if (!strstr(basename(osx_path), ".app"))
		return dir;
	q_strlcpy (osx_path, dirname(osx_path), sizeof(osx_path));
	return osx_path;
}

static void Sys_GetBasedir (char *argv0, char *dst, size_t dstsize)
{
	char	*tmp;

	if (realpath(argv0, dst) == NULL)
	{
		perror("realpath");
		if (getcwd(dst, dstsize - 1) == NULL)
	_fail:		Sys_Error ("Couldn't determine current directory");
	}
	else
	{
		/* strip off the binary name */
		if (! (tmp = strdup (dst))) goto _fail;
		q_strlcpy (dst, dirname(tmp), dstsize);
		free (tmp);
	}

	tmp = OSX_StripAppBundle(dst);
	if (tmp != dst)
		q_strlcpy (dst, tmp, dstsize);

	/* dst is now the folder holding Quakespasm.app; undo translocation on it
	 * by resolving the .app (the unit macOS translocates) and stripping it. */
	if (strstr(dst, "/AppTranslocation/"))
	{
		char	app[MAX_OSPATH], real[MAX_OSPATH];
		if (realpath(argv0, app) != NULL)
		{
			char *p = strstr(app, ".app/Contents/MacOS/");
			if (p)
			{
				p[4] = 0;	/* keep ".app" */
				if (OSX_Untranslocate(app, real, sizeof(real)))
				{
					printf("App Translocation: resolved %s\n", real);
					q_strlcpy(dst, dirname(real), dstsize);
				}
			}
		}
		OSX_FixTranslocatedBasedir(dst, dstsize);
	}
}
#else
static void Sys_GetBasedir (char *argv0, char *dst, size_t dstsize)
{
	char	*tmp;

	#ifdef PLATFORM_HAIKU
	if (realpath(argv0, dst) == NULL)
	{
		perror("realpath");
		if (getcwd(dst, dstsize - 1) == NULL)
	_fail:		Sys_Error ("Couldn't determine current directory");
	}
	else
	{
		/* strip off the binary name */
		if (! (tmp = strdup (dst))) goto _fail;
		q_strlcpy (dst, dirname(tmp), dstsize);
		free (tmp);
	}
	#else
	if (getcwd(dst, dstsize - 1) == NULL)
		Sys_Error ("Couldn't determine current directory");

	tmp = dst;
	while (*tmp != 0)
		tmp++;
	while (*tmp == 0 && tmp != dst)
	{
		--tmp;
		if (tmp != dst && *tmp == '/')
			*tmp = 0;
	}
	#endif
}
#endif

void Sys_Init (void)
{
	const char* term = getenv("TERM");
	stdinIsATTY = isatty(STDIN_FILENO) &&
			!(term && (!strcmp(term, "raw") || !strcmp(term, "dumb")));

	/* Console input must also work when stdin is a PIPE or a FIFO, not just a
	 * terminal. The shipped systemd unit hands the server a FIFO on fd 0 so an
	 * operator can `echo "map e1m2" > /run/quakespasm-server/console`, and
	 * isatty() is false for that, so gating console input on stdinIsATTY alone
	 * threw every one of those commands away.
	 *
	 * Silently, which is the bad part: a write into a FIFO nobody reads still
	 * succeeds, so `tee` exits 0 and every layer above is told the command
	 * landed. Map changes and cvar sets were reported as applied and had no
	 * effect on the running server.
	 *
	 * This function is adapted from ioquake3, and that is where the bug came
	 * in: ioquake3's CON_Input has `if (ttycon_on) {...} else if (stdin_active)
	 * {...}`, and only the first half was carried across. Restoring the second
	 * half is all this is. The select()/read() loop below already handles a
	 * pipe correctly, it was just never reached.
	 *
	 * Deliberately NOT accepting a character device: an unattached service gets
	 * /dev/null on fd 0, where select() reports readable forever and read()
	 * returns 0, so treating that as a console would spin. */
	{
		struct stat st;
		stdinReadable = stdinIsATTY;
		if (!stdinReadable && fstat(STDIN_FILENO, &st) == 0 &&
		    (S_ISFIFO(st.st_mode) || S_ISSOCK(st.st_mode)))
			stdinReadable = true;
	}

	if (!stdinReadable)
		Sys_Printf("Terminal input not available.\n");
	else if (!stdinIsATTY)
		Sys_Printf("Console input: reading commands from a pipe.\n");

	memset (cwd, 0, sizeof(cwd));
	Sys_GetBasedir(host_parms->argv[0], cwd, sizeof(cwd));
	host_parms->basedir = cwd;
#ifndef DO_USERDIRS
	host_parms->userdir = host_parms->basedir; /* code elsewhere relies on this ! */
#else
	memset (userdir, 0, sizeof(userdir));
	Sys_GetUserdir (host_parms->argc, host_parms->argv, userdir, sizeof(userdir));
	Sys_mkdir (userdir);
	host_parms->userdir = userdir;
#endif
	host_parms->numcpus = Sys_NumCPUs ();
	Sys_Printf("Detected %d CPUs.\n", host_parms->numcpus);
}

void Sys_mkdir (const char *path)
{
	int rc = mkdir (path, 0777);
	if (rc != 0 && errno == EEXIST)
	{
		struct stat st;
		if (stat(path, &st) == 0 && S_ISDIR(st.st_mode))
			rc = 0;
	}
	if (rc != 0)
	{
		rc = errno;
		Sys_Error("Unable to create directory %s: %s", path, strerror(rc));
	}
}

static const char errortxt1[] = "\nERROR-OUT BEGIN\n\n";
static const char errortxt2[] = "\nQUAKE ERROR: ";

void Sys_Error (const char *error, ...)
{
	va_list		argptr;
	char		text[1024];

	host_parms->errstate++;

	va_start (argptr, error);
	q_vsnprintf (text, sizeof(text), error, argptr);
	va_end (argptr);

	fputs (errortxt1, stderr);
	Host_Shutdown ();
	fputs (errortxt2, stderr);
	fputs (text, stderr);
	fputs ("\n\n", stderr);
	if (!isDedicated)
		PL_ErrorDialog(text);

	exit (1);
}

void Sys_Printf (const char *fmt, ...)
{
	va_list argptr;

	va_start(argptr, fmt);
	vprintf(fmt, argptr);
	va_end(argptr);
}

void Sys_Quit (void)
{
	Host_Shutdown();

	exit (0);
}

double Sys_DoubleTime (void)
{
	return SDL_GetTicks() / 1000.0;
}

const char *Sys_ConsoleInput (void)
{
	static qboolean	con_eof = false;
	static qboolean	warned_nowriter = false;
	static char	con_text[256];
	static int	textlen;
	char		c;
	fd_set		set;
	struct timeval	timeout;

	if (!stdinReadable || con_eof)
		return NULL;

	FD_ZERO (&set);
	FD_SET (0, &set);	// stdin
	timeout.tv_sec = 0;
	timeout.tv_usec = 0;

	while (select (1, &set, NULL, NULL, &timeout))
	{
		if (read(0, &c, 1) <= 0)
		{
			if (stdinIsATTY)
			{
				// A terminal really has reached end of input.
				// Finish processing whatever is already in the
				// buffer (if anything), then stop reading
				con_eof = true;
				c = '\n';
			}
			else
			{
				// A FIFO reads EOF whenever no process holds it
				// open for writing, and that is its ordinary
				// state BETWEEN commands, not an error: every
				// `echo ... > console` closes the FIFO when it
				// finishes. Latching con_eof here would kill the
				// console for the life of the process the first
				// time that happened, after the line above had
				// already reported it working, which is the same
				// silent lie this function was just fixed for.
				//
				// The shipped unit never reaches this, because it
				// holds the FIFO open read-write itself
				// (`exec 3<>` in ExecStart) so the server is its
				// own writer. Anything that gets here is opening
				// the FIFO read-only instead, systemd's
				// StandardInput=file: being the likely way, so
				// say what to do about it and keep reading.
				if (!warned_nowriter)
				{
					warned_nowriter = true;
					Sys_Printf("Console input: no writer on the FIFO. Hold it open read-write (exec 3<>) or commands will be missed.\n");
				}
				return NULL;
			}
		}
		if (c == '\n' || c == '\r')
		{
			con_text[textlen] = '\0';
			textlen = 0;
			return con_text;
		}
		else if (c == 8)
		{
			if (textlen)
			{
				textlen--;
				con_text[textlen] = '\0';
			}
			continue;
		}
		con_text[textlen] = c;
		textlen++;
		if (textlen < (int) sizeof(con_text))
			con_text[textlen] = '\0';
		else
		{
		// buffer is full
			textlen = 0;
			con_text[0] = '\0';
			Sys_Printf("\nConsole input too long!\n");
			break;
		}
	}

	return NULL;
}

void Sys_Sleep (unsigned long msecs)
{
/*	usleep (msecs * 1000);*/
	SDL_Delay (msecs);
}

void Sys_SendKeyEvents (void)
{
	IN_Commands();		//ericw -- allow joysticks to add keys so they can be used to confirm SCR_ModalMessage
	IN_SendKeyEvents();
}

