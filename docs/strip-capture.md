# Capturing film before selecting frames

Some scanners move film while they scan. A small preview followed by a separate scan of each
frame can feed the film past the pictures you meant to scan. These scanners need a different
order: capture once at the final resolution, then select the pictures in the saved image.

**Settings > Scanner > Scan workflow** uses the driver's hints by default. Choose **Scan selected
areas** or **Scan whole images, then split** to override them for this scanner and driver.
Scanning selected areas keeps the existing Preview, Detect frames and Scan controls.

For a feed-through scanner, **Preview** remains optional. It scans a whole acquisition at the
preview resolution offered by the driver. Preview does advance the film, so it may need loading
again before another scan. MiniLab does not turn a preview into final frames or use its boxes to
request separate scans of the same moving strip.

**Scan** collects the available acquisitions at the selected final resolution, with optional infrared.
Batch-capable drivers start with **Capture all loaded film** enabled. Review starts after collection.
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
| Moving source | Feeder source or an unknown line count from `sane_get_parameters` | Suggest whole acquisitions |
| Batch acquisition | Feeder source, or a moving source with an active `page-loaded` sensor | Enable **Capture all loaded film** by default |
| Input sensor | Active standard `page-loaded` boolean | Stop before starting an empty acquisition |
| End of input | `SANE_STATUS_NO_DOCS` | Finish a batch normally, including drivers without a sensor |
| Release film | Active, settable standard `eject` button | Offer **Eject film**, only while idle |

Reading capabilities does not call `sane_start`. A sensor exposed by an ordinary flatbed does
not by itself make the flatbed a moving source. A driver with less information can still use
single acquisitions by choosing the workflow manually. If several sources are available, the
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

## Workflow settings

**Settings > Scanner > Scan workflow** replaces the scanner-type buttons on Scan. Automatic
uses the current source's driver hint. SANE feeder sources and an unknown frame height suggest
whole acquisitions; a known frame height suggests scanning regions. A failed parameter query
leaves the hint unknown. These are workflow hints, not a physical scanner classification.
See the [SANE parameter specification](https://sane-project.gitlab.io/standard/api.html).

Choose **Scan selected areas** or **Scan whole images, then split** when the hint does not fit.
The override is saved in the library's `scanners.json`, per scanner name and driver, alongside
raw settings. Changing or resetting raw settings keeps the workflow. Returning to Automatic
follows source changes again. Driver backends can supply another hint through the shared
capabilities API without a scanner-model list. TWAIN currently supplies no workflow hint.
Saved whole acquisitions remain reviewable when no scanner is connected.

Whole-image batches collect all available acquisitions before opening frame selection. Their
list updates during collection, but the first image does not interrupt the batch to open a review.
**Capture all loaded film** is on initially when batch transport is available; turning it off
requests a single acquisition. The input sensor and end-of-input status still belong to the
driver, so an unavailable sensor does not cause a guessed transport command.

Whole film images can contain exposed perforations without flatbed holder edges. Their frame
suggestions sample a central band based on the roll's format instead of fitting a false opening
to the perforations. The full scanned width stays visible for manual adjustment. Half frames
and panoramic crops still use the roll format, free resizing or a custom ratio. Old automatic
suggestions are detected again when opened; hand-edited boxes are retained. The source images
are unchanged, and frames still enter the roll only after **Add selected frames**.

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
