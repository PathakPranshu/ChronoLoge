package com.example.chronologe

import android.graphics.Typeface
import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.io.File

// Named families can be passed to Flutter directly, including manufacturer additions.
internal fun systemFontFamilies(): List<String> {
    val names = mutableSetOf("serif", "monospace", "sans-serif-condensed", "sans-serif-medium", "casual", "cursive")
    for (file in listOf("/system/etc/font_fallback.xml", "/system/etc/fonts.xml", "/product/etc/fonts_customization.xml")) {
        runCatching {
            File(file).inputStream().buffered().use { stream ->
                val parser = Xml.newPullParser()
                parser.setInput(stream, null)
                while (parser.next() != XmlPullParser.END_DOCUMENT) {
                    if (parser.eventType == XmlPullParser.START_TAG && parser.name == "family") {
                        parser.getAttributeValue(null, "name")?.let(names::add)
                    }
                }
            }
        }
    }
    return names.filter { name ->
        !name.contains("emoji", ignoreCase = true) &&
            Typeface.create(name, Typeface.NORMAL) != Typeface.DEFAULT
    }.sorted()
}
