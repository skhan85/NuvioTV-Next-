package com.nuvio.app.khanflix.home

/**
 * KhanFliX: with KhanFliX Style on, a collection folder's tile shows its first title's wide
 * picture (backdrop) rather than its poster, as the iPhone app does. Set from Swift
 * (`KhanFliXStyle.paintAccents()`); read by `FolderCoverResolver`.
 */
object KhanFliXFolderStyle {
    var preferBackdrop: Boolean = true
}
