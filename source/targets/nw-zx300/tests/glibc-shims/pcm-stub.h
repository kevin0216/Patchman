/* What the harness and its ALSA stand-in agree a pcm handle and a params block are. */
typedef struct { int fd; int frame_bytes; } pm_pcm;
typedef struct { unsigned rate; int fmt; unsigned ch; } pm_params;
