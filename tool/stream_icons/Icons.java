import java.awt.*;
import java.awt.image.BufferedImage;
import java.io.File;
import javax.imageio.ImageIO;

// Original monograms with a cast indicator. Only the PNGs go into the APK.
class Icons {
    public static void main(String[] args) throws Exception {
        draw(args[0], "rouvy", 0xffdc00, 0x111837, "R");
        draw(args[0], "zwift", 0xf85700, 0xffffff, "Z");
        draw(args[0], "mywhoosh", 0x19245c, 0x5df1f4, "W");
    }

    static void draw(String dir, String file, int background, int ink, String letter) throws Exception {
        BufferedImage icon = new BufferedImage(192, 192, BufferedImage.TYPE_INT_ARGB);
        Graphics2D g = icon.createGraphics();
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setColor(new Color(background));
        g.fillRoundRect(4, 4, 184, 184, 46, 46);
        g.setColor(new Color(ink));
        Font font = new Font(Font.SANS_SERIF, Font.BOLD | Font.ITALIC, 120);
        Shape glyph = font.createGlyphVector(g.getFontRenderContext(), letter).getOutline();
        Rectangle bounds = glyph.getBounds();
        g.translate(96 - bounds.getCenterX(), 90 - bounds.getCenterY());
        g.fill(glyph);
        g.translate(bounds.getCenterX() - 96, bounds.getCenterY() - 90);
        g.setStroke(new BasicStroke(6));
        g.fillOval(22, 160, 10, 10);
        for (int r : new int[]{17, 30}) g.drawArc(26-r, 166-r, 2*r, 2*r, 0, 90);
        g.dispose();
        ImageIO.write(icon, "png", new File(dir, file + ".png"));
    }
}
