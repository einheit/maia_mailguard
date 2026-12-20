<?php
    /*
     * chart_bars.php: A horizontal bar chart drawn with PHP's GD, for the
     * virus and SpamAssassin rule charts (chart_virus.php, chart_rules.php):
     * one bar per name, longest first, with the count at the end of the bar.
     * Needs nothing beyond GD, which the statistics chart (chart_stats.php)
     * already uses.
     *
     * $chart_font in config.php: the path of a TrueType font file for the
     * text; empty or not a file: GD's built-in font, which shows only plain
     * ASCII, so text in other scripts falls back to the English given.
     */

    /*
     * chart_bars_size(): The image's layout: a thumbnail (?thumb=1, as the
     *                    statistics pages show it) or the full-size chart.
     */
function chart_bars_size($thumb)
{
    if ($thumb) {
        return array("limit" => 7, "width" => 400, "height" => 200,
                     "label_width" => 160, "title_size" => 10, "text_size" => 7,
                     "title_font" => 3, "text_font" => 2);
    }
    return array("limit" => 25, "width" => 700, "height" => 500,
                 "label_width" => 200, "title_size" => 13, "text_size" => 8,
                 "title_font" => 5, "text_font" => 2);
}


    /*
     * chart_bars_colour(): A GD colour from "#RRGGBB", "#RGB" or a few colour
     *                      names, as System Configuration's chart colours
     *                      are kept; grey for anything else. $darker: a
     *                      darker shade of it.
     */
function chart_bars_colour($image, $value, $darker = false)
{
    $names = array("red" => "FF0000", "green" => "008000", "blue" => "0000FF",
                   "yellow" => "FFFF00", "orange" => "FFA500", "gray" => "808080",
                   "grey" => "808080", "white" => "FFFFFF", "black" => "000000",
                   "pink" => "FFC0CB", "purple" => "800080", "cyan" => "00FFFF");
    $hex = strtolower(trim((string) $value));
    if (isset($names[$hex])) {
        $hex = $names[$hex];
    }
    $hex = ltrim($hex, "#");
    if (strlen($hex) == 3) {
        $hex = $hex[0] . $hex[0] . $hex[1] . $hex[1] . $hex[2] . $hex[2];
    }
    if (!preg_match('/^[0-9a-f]{6}$/i', $hex)) {
        $hex = "999999";
    }
    $rgb = array(hexdec(substr($hex, 0, 2)), hexdec(substr($hex, 2, 2)), hexdec(substr($hex, 4, 2)));
    if ($darker) {
        // an outline that shows even a pale colour against white
        foreach ($rgb as $i => $c) {
            $rgb[$i] = (int) round($c * 0.55);
        }
    }
    return imagecolorallocate($image, $rgb[0], $rgb[1], $rgb[2]);
}


    /*
     * chart_bars_text(): Draws $text with its baseline at $y (TrueType) or
     *                    its top at $y - the font's height (built-in font),
     *                    so both line up alike. chart_bars_width() measures
     *                    it.
     */
function chart_bars_text($image, $font, $size, $builtin, $x, $y, $colour, $text)
{
    if ($font !== "") {
        imagettftext($image, $size, 0, (int) $x, (int) $y, $colour, $font, $text);
    } else {
        imagestring($image, $builtin, (int) $x, (int) $y - imagefontheight($builtin) + 2, $text, $colour);
    }
}

function chart_bars_width($font, $size, $builtin, $text)
{
    if ($font !== "") {
        $box = imagettfbbox($size, 0, $font, $text);
        return abs($box[2] - $box[0]);
    }
    return imagefontwidth($builtin) * strlen($text);
}


    /*
     * chart_bars_fit(): $text cut short with "..." to fit $width pixels.
     */
function chart_bars_fit($font, $size, $builtin, $text, $width)
{
    if (chart_bars_width($font, $size, $builtin, $text) <= $width) {
        return $text;
    }
    while ($text !== "" && chart_bars_width($font, $size, $builtin, $text . "...") > $width) {
        $text = function_exists("mb_substr") ? mb_substr($text, 0, -1, "UTF-8") : substr($text, 0, -1);
    }
    return $text . "...";
}


    /*
     * chart_bars_png(): Sends the chart as a PNG.
     *
     *   $title, $empty  the title, and the text shown when there are no
     *                   rows; $title_en, $empty_en the English ones, used
     *                   when the built-in font cannot show them
     *   $rows           array(array(name, count), ...), largest first
     *   $colour         the bars' colour
     *   $thumb          a thumbnail or the full-size chart
     */
function chart_bars_png($title, $title_en, $empty, $empty_en, $rows, $colour, $thumb)
{
    global $chart_font;

    $s = chart_bars_size($thumb);
    $font = (isset($chart_font) && is_string($chart_font) && $chart_font !== "" && is_file($chart_font)) ? $chart_font : "";
    if ($font === "") {
        // GD's built-in font is ISO-8859-2: plain ASCII only, to be safe
        $ascii = '/^[\x20-\x7E]*$/';
        $title = preg_match($ascii, $title) ? $title : $title_en;
        $empty = preg_match($ascii, $empty) ? $empty : $empty_en;
        foreach ($rows as $i => $row) {
            $rows[$i][0] = preg_replace('/[^\x20-\x7E]/', '?', $row[0]);
        }
    }

    $image = imagecreatetruecolor($s["width"], $s["height"]);
    $white = imagecolorallocate($image, 255, 255, 255);
    $text = imagecolorallocate($image, 30, 30, 30);
    $muted = imagecolorallocate($image, 110, 110, 110);
    $line = imagecolorallocate($image, 200, 200, 200);
    $bar = chart_bars_colour($image, $colour);
    $edge = chart_bars_colour($image, $colour, true);
    imagefill($image, 0, 0, $white);

    $pad = $thumb ? 8 : 14;
    $title_y = $pad + ($font !== "" ? $s["title_size"] + 2 : imagefontheight($s["title_font"]));
    chart_bars_text($image, $font, $s["title_size"], $s["title_font"], $pad, $title_y, $text, $title);

    if (empty($rows)) {
        chart_bars_text($image, $font, $s["text_size"], $s["text_font"], $pad, $title_y + ($thumb ? 30 : 40), $muted,
                        chart_bars_fit($font, $s["text_size"], $s["text_font"], $empty, $s["width"] - 2 * $pad));
    } else {
        $max = 0;
        $widest = 0;
        foreach ($rows as $row) {
            $max = max($max, $row[1]);
            $widest = max($widest, chart_bars_width($font, $s["text_size"], $s["text_font"], number_format($row[1])));
        }
        $top = $title_y + ($thumb ? 10 : 16);
        $row_height = min($thumb ? 24 : 26, ($s["height"] - $top - $pad) / count($rows));
        $bar_height = max(3, (int) round($row_height * 0.65));
        $bars_left = $pad + $s["label_width"] + 8;
        $bars_room = $s["width"] - $pad - $widest - 6 - $bars_left;
        $text_height = ($font !== "") ? $s["text_size"] : imagefontheight($s["text_font"]) - 4;

        imageline($image, $bars_left, (int) $top, $bars_left, (int) ($top + $row_height * count($rows)), $line);
        foreach ($rows as $i => $row) {
            $y = $top + $i * $row_height + ($row_height - $bar_height) / 2;
            $baseline = (int) round($y + $bar_height / 2 + $text_height / 2);
            $label = chart_bars_fit($font, $s["text_size"], $s["text_font"], $row[0], $s["label_width"]);
            $label_x = $bars_left - 8 - chart_bars_width($font, $s["text_size"], $s["text_font"], $label);
            chart_bars_text($image, $font, $s["text_size"], $s["text_font"], $label_x, $baseline, $text, $label);
            $length = ($max > 0) ? max(1, (int) round($bars_room * $row[1] / $max)) : 1;
            imagefilledrectangle($image, $bars_left + 1, (int) round($y), $bars_left + $length, (int) round($y) + $bar_height - 1, $bar);
            imagerectangle($image, $bars_left + 1, (int) round($y), $bars_left + $length, (int) round($y) + $bar_height - 1, $edge);
            chart_bars_text($image, $font, $s["text_size"], $s["text_font"], $bars_left + $length + 6, $baseline, $muted,
                            number_format($row[1]));
        }
    }

    header("Content-Type: image/png");
    header("Cache-Control: no-store, no-cache, must-revalidate");
    imagepng($image);
    imagedestroy($image);
}

?>
