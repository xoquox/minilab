# Capturing film before selecting frames

Some scanners move film while they scan. A small preview followed by a separate scan of each
frame can feed the film past the pictures you meant to scan. These scanners need a different
order: capture once at the final resolution, then select the pictures in the saved image.

At the top of the Scan page, choose **Flatbed scanner** or **Feed-through scanner**. This
choice describes how the scanner handles film; it is independent of its model and driver.
Flatbed scanning keeps the existing Preview, Detect frames and Scan controls.

For a feed-through scanner, **Preview** remains optional. It scans a whole acquisition at the
preview resolution offered by the driver. Preview does advance the film, so it may need loading
again before another scan. MiniLab does not turn a preview into final frames or use its boxes to
request separate scans of the same moving strip.

**Scan** takes a whole acquisition at the selected final resolution, with optional infrared.
It needs neither a preview nor frame boxes. One acquisition can contain several strips if that
is how the driver sends them. MiniLab does not assume that one scanner acquisition means one
film strip or one photograph.

Use the existing frame editor to detect, add, split, remove and resize the boxes. Free shapes
and custom ratios also allow half frames and panoramic crops. Only checked boxes join the roll
when you choose **Add selected frames**. They then use the ordinary Develop workspace, including
infrared dust removal when an IR channel was captured. Adding frames does not scan again.
Assigned captures stay available to inspect, with their boxes locked. Further crop changes are
made in Develop, where the frame already belongs.

An unassigned capture and its boxes survive closing MiniLab. **Remove capture review** asks
before deleting an unassigned capture. If any frame already uses its pixels, removing the review
keeps the shared scan, infrared channel and thumbnail.

## Driver capabilities

The workflow is available manually on every platform, using MiniLab's existing scanner interface.
It uses the current SANE or TWAIN driver and does not contain model names, USB IDs, transport
commands or a private backend. Drivers remain separately installed system components.

SANE currently supplies the optional transport capabilities:

| Capability | How MiniLab reads it | Behaviour |
| --- | --- | --- |
| Moving source | Feeder source or an unknown line count from `sane_get_parameters` | Select the feed-through scanner type initially |
| Batch acquisition | Feeder source, or a moving source with an active `page-loaded` sensor | Offer **Capture all loaded film** |
| Input sensor | Active standard `page-loaded` boolean | Stop before starting an empty acquisition |
| End of input | `SANE_STATUS_NO_DOCS` | Finish a batch normally, including drivers without a sensor |
| Release film | Active, settable standard `eject` button | Offer **Eject film**, only while idle |

Reading capabilities does not call `sane_start`. A sensor exposed by an ordinary flatbed does
not by itself make the flatbed a moving source. A driver with less information can still use
single acquisitions by choosing the scanner type manually. If several sources are available, the
source menu makes the choice explicit. Film is preferred initially, then a feeder, then the
driver's current source. Reopening after an error keeps the chosen source.

**Stop after this scan** lets the current acquisition finish and saves it before stopping the
batch. It does not interrupt transport in the middle. Completed captures also remain saved if a
later acquisition fails. Batch mode has no promise about the number of strips in each returned
image; that belongs to the driver.

On moving sources, IR must be delivered with the colour acquisition, as RGBI samples or frames
requested by an IR switch. A separate IR-only mode or source could start feeding the next film,
so MiniLab does not offer that method for a moving source. Stationary sources retain their
existing separate-pass support. TWAIN currently uses manual single acquisition for this workflow;
its optional feeder sensor and eject controls are not mapped here.

## Storage and testing

Full-resolution RGB and registered IR live once in the roll's `scans/` folder. Small previews
live in `thumbs/`, while capture metadata and editable boxes live in `captures/`. The capture is
listed only after its pixel files and preview have been written. Frames reference those shared
files with a crop, rather than making a full strip copy for each frame. RGB and IR use the same
pixel rectangle. X and Y preview scales are converted separately to handle rounding on long strips.

A saved raw acquisition can also enter this review without using a scanner:

```sh
minilab capture strip.tif --roll /path/to/library/My-roll --dpi 1800
```

This command expects an existing roll, keeps the input file unchanged, and adds no frames until
the review is confirmed in the app. It also reads an IR channel or sidecar supported by MiniLab's
existing image reader.

Synthetic SANE tests cover capability queries, fixed and unknown heights, sources with no source
option, sensors, end-of-input, RGB/IR transport, saving completed scans after Stop and reuse of
the normal frame editor. Storage tests cover reopen, shared source files, exact crops, safe retries
and deletion. Physical transport for this MiniLab workflow still needs checking with each real
driver and device. The Reflecta PF135 needs the separately patched SANE backend until that support
is available from SANE upstream; MiniLab itself has no PF135-specific code.

When the driver offers different X and Y resolutions, whole acquisitions use the same native
archive path as frame scanning. The roll keeps capture-numbered native RGB and IR TIFFs beside
the square-pixel working files. Reviewed frames retain their native-file references and original
X/Y resolution metadata. Removing a review keeps all these sources when frames already use them.
