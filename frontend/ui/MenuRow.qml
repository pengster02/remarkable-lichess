import QtQuick 2.5

// A framed ListRow under its original name and API: title, subtitle,
// wrapSubtitle, minimumHeight, marker (now the trailing value), highlighted
// (the current row: heavy outline and bold title), clicked. New rows should
// use ListRow directly.
ListRow {
    id: menuRow
    property string marker: ""

    value: menuRow.marker
    subtitleItem.objectName: "menuRowSubtitle"
}
