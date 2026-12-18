import Foundation
import CoreGraphics

// Original InkMind practice sheet. The same paths drive both the outline
// and its registered color key, independently of screen scale or orientation.
enum ColoringButterfly {
    static let width = 2400
    static let height = 1432
    static let palette:[UInt32] = [0xffD4EBF6, 0xff94D7F8, 0xff47A3EB, 0xff4668D5, 0xffC1CB8C, 0xff848834, 0xff5B4626]

    static func apply(to raster:ColoringRaster) throws {
        guard raster.width == width, raster.height == height,
              let space = CGColorSpace(name:CGColorSpace.sRGB) else { throw ColoringRaster.Failure.invalidPage }
        var reference = [UInt32](repeating:.max,count:width*height)
        try reference.withUnsafeMutableBytes { raw in
            let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(data:raw.baseAddress,width:width,height:height,bitsPerComponent:8,
                                      bytesPerRow:width*4,space:space,bitmapInfo:flags)
            else { throw ColoringRaster.Failure.invalidPage }
            draw(ctx,outline:false)
        }
        guard raster.assignNumbers(from:reference,palette:palette) else { throw ColoringRaster.Failure.invalidPage }
    }

    static func draw(_ ctx:CGContext,outline:Bool) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x:0,y:CGFloat(height))
        ctx.scaleBy(x:4,y:-4)
        ctx.setLineWidth(2.1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(gray:0,alpha:1)
        func ink(_ index:Int) {
            if outline { ctx.setFillColor(gray:1,alpha:1); return }
            let c = palette[index-1]
            ctx.setFillColor(red:CGFloat(c & 255)/255,green:CGFloat((c>>8) & 255)/255,
                             blue:CGFloat((c>>16) & 255)/255,alpha:1)
        }
        func paint(_ index:Int,_ make:(CGMutablePath)->Void) {
            let path = CGMutablePath()
            make(path)
            ctx.addPath(path)
            if index == 0 { ctx.strokePath(); return }
            ink(index)
            ctx.drawPath(using:outline ? .fillStroke : .fill)
        }
        ink(1)
        ctx.fill(CGRect(x:0,y:0,width:600,height:358))
        for side in 0...1 {
            ctx.saveGState()
            if side == 1 { ctx.translateBy(x:600,y:0); ctx.scaleBy(x:-1,y:1) }
            paint(7) { path in
                path.move(to:.init(x:290,y:183))
                path.addCurve(to:.init(x:43,y:15),control1:.init(x:257,y:91),control2:.init(x:119,y:14))
                path.addCurve(to:.init(x:28,y:76),control1:.init(x:14,y:15),control2:.init(x:13,y:43))
                path.addCurve(to:.init(x:61,y:136),control1:.init(x:39,y:100),control2:.init(x:48,y:110))
                path.addCurve(to:.init(x:170,y:209),control1:.init(x:78,y:172),control2:.init(x:114,y:199))
                path.addCurve(to:.init(x:290,y:189),control1:.init(x:211,y:216),control2:.init(x:268,y:205))
                path.closeSubpath()
            }
            paint(5) { path in
                path.move(to:.init(x:273,y:157))
                path.addCurve(to:.init(x:73,y:38),control1:.init(x:215,y:89),control2:.init(x:128,y:43))
                path.addCurve(to:.init(x:273,y:157),control1:.init(x:100,y:76),control2:.init(x:189,y:110))
                path.closeSubpath()
            }
            paint(2) { path in
                path.move(to:.init(x:55,y:46))
                path.addCurve(to:.init(x:121,y:124),control1:.init(x:61,y:84),control2:.init(x:78,y:109))
                path.addCurve(to:.init(x:265,y:173),control1:.init(x:171,y:141),control2:.init(x:219,y:154))
                path.addCurve(to:.init(x:55,y:46),control1:.init(x:172,y:116),control2:.init(x:96,y:107))
                path.closeSubpath()
            }
            paint(3) { path in
                path.move(to:.init(x:92,y:124))
                path.addCurve(to:.init(x:257,y:185),control1:.init(x:114,y:162),control2:.init(x:169,y:183))
                path.addCurve(to:.init(x:92,y:124),control1:.init(x:213,y:163),control2:.init(x:134,y:147))
                path.closeSubpath()
            }
            paint(6) { path in
                path.move(to:.init(x:154,y:182))
                path.addQuadCurve(to:.init(x:265,y:193),control:.init(x:199,y:192))
                path.addQuadCurve(to:.init(x:154,y:182),control:.init(x:210,y:217))
                path.closeSubpath()
            }
            paint(3) { path in
                path.move(to:.init(x:33,y:37))
                path.addCurve(to:.init(x:51,y:37),control1:.init(x:33,y:24),control2:.init(x:51,y:24))
                path.addCurve(to:.init(x:33,y:37),control1:.init(x:51,y:50),control2:.init(x:33,y:50))
                path.closeSubpath()
            }
            paint(5) { path in
                path.move(to:.init(x:43,y:73))
                path.addQuadCurve(to:.init(x:59,y:92),control:.init(x:53,y:63))
                path.addQuadCurve(to:.init(x:43,y:73),control:.init(x:44,y:97))
                path.closeSubpath()
            }
            paint(4) { path in
                path.move(to:.init(x:69,y:121))
                path.addCurve(to:.init(x:91,y:151),control1:.init(x:79,y:118),control2:.init(x:91,y:137))
                path.addCurve(to:.init(x:69,y:121),control1:.init(x:79,y:151),control2:.init(x:68,y:134))
                path.closeSubpath()
            }
            paint(2) { path in
                path.move(to:.init(x:105,y:163))
                path.addCurve(to:.init(x:132,y:182),control1:.init(x:109,y:155),control2:.init(x:129,y:168))
                path.addQuadCurve(to:.init(x:105,y:163),control:.init(x:111,y:184))
                path.closeSubpath()
            }
            paint(7) { path in
                path.move(to:.init(x:290,y:188))
                path.addCurve(to:.init(x:169,y:208),control1:.init(x:258,y:200),control2:.init(x:213,y:214))
                path.addCurve(to:.init(x:85,y:269),control1:.init(x:121,y:201),control2:.init(x:78,y:235))
                path.addCurve(to:.init(x:112,y:297),control1:.init(x:88,y:282),control2:.init(x:106,y:285))
                path.addCurve(to:.init(x:141,y:317),control1:.init(x:117,y:311),control2:.init(x:124,y:317))
                path.addCurve(to:.init(x:184,y:333),control1:.init(x:150,y:337),control2:.init(x:167,y:341))
                path.addCurve(to:.init(x:229,y:326),control1:.init(x:199,y:351),control2:.init(x:221,y:345))
                path.addCurve(to:.init(x:290,y:188),control1:.init(x:264,y:316),control2:.init(x:283,y:259))
                path.closeSubpath()
            }
            paint(6) { path in
                path.move(to:.init(x:263,y:209))
                path.addCurve(to:.init(x:129,y:231),control1:.init(x:211,y:221),control2:.init(x:165,y:205))
                path.addQuadCurve(to:.init(x:263,y:209),control:.init(x:175,y:255))
                path.closeSubpath()
            }
            paint(5) { path in
                path.move(to:.init(x:272,y:214))
                path.addQuadCurve(to:.init(x:195,y:241),control:.init(x:233,y:230))
                path.addCurve(to:.init(x:151,y:288),control1:.init(x:172,y:250),control2:.init(x:166,y:271))
                path.addCurve(to:.init(x:272,y:214),control1:.init(x:203,y:282),control2:.init(x:247,y:249))
                path.closeSubpath()
            }
            paint(2) { path in
                path.move(to:.init(x:276,y:221))
                path.addQuadCurve(to:.init(x:188,y:291),control:.init(x:233,y:269))
                path.addQuadCurve(to:.init(x:276,y:221),control:.init(x:248,y:317))
                path.closeSubpath()
            }
            paint(4) { path in
                path.move(to:.init(x:102,y:261))
                path.addCurve(to:.init(x:160,y:261),control1:.init(x:103,y:225),control2:.init(x:158,y:226))
                path.addCurve(to:.init(x:102,y:261),control1:.init(x:162,y:297),control2:.init(x:101,y:300))
                path.closeSubpath()
            }
            paint(3) { path in
                path.move(to:.init(x:116,y:257))
                path.addCurve(to:.init(x:146,y:257),control1:.init(x:116,y:238),control2:.init(x:146,y:238))
                path.addCurve(to:.init(x:116,y:257),control1:.init(x:146,y:276),control2:.init(x:116,y:276))
                path.closeSubpath()
            }
            paint(5) { path in
                path.move(to:.init(x:150,y:306))
                path.addCurve(to:.init(x:178,y:307),control1:.init(x:151,y:291),control2:.init(x:176,y:289))
                path.addCurve(to:.init(x:150,y:306),control1:.init(x:177,y:324),control2:.init(x:153,y:325))
                path.closeSubpath()
            }
            paint(3) { path in
                path.move(to:.init(x:194,y:318))
                path.addCurve(to:.init(x:220,y:317),control1:.init(x:195,y:302),control2:.init(x:219,y:301))
                path.addCurve(to:.init(x:194,y:318),control1:.init(x:221,y:336),control2:.init(x:194,y:337))
                path.closeSubpath()
            }
            paint(6) { path in
                path.move(to:.init(x:238,y:305))
                path.addQuadCurve(to:.init(x:269,y:260),control:.init(x:262,y:259))
                path.addQuadCurve(to:.init(x:238,y:305),control:.init(x:266,y:295))
                path.closeSubpath()
            }
            paint(0) { path in
                path.move(to:.init(x:294,y:124))
                path.addQuadCurve(to:.init(x:247,y:60),control:.init(x:285,y:78))
                path.addCurve(to:.init(x:238,y:73),control1:.init(x:228,y:51),control2:.init(x:218,y:74))
                path.addQuadCurve(to:.init(x:240,y:67),control:.init(x:245,y:71))
            }
            ctx.restoreGState()
        }
        paint(7) { path in
            path.move(to:.init(x:300,y:147))
            path.addCurve(to:.init(x:300,y:298),control1:.init(x:274,y:147),control2:.init(x:285,y:267))
            path.addCurve(to:.init(x:300,y:147),control1:.init(x:315,y:267),control2:.init(x:326,y:147))
            path.closeSubpath()
        }
        paint(3) { path in
            path.move(to:.init(x:285,y:137))
            path.addCurve(to:.init(x:315,y:137),control1:.init(x:285,y:115),control2:.init(x:315,y:115))
            path.addCurve(to:.init(x:285,y:137),control1:.init(x:315,y:157),control2:.init(x:285,y:157))
            path.closeSubpath()
        }
        paint(6) { path in
            path.move(to:.init(x:300,y:154))
            path.addCurve(to:.init(x:300,y:205),control1:.init(x:286,y:154),control2:.init(x:291,y:205))
            path.addCurve(to:.init(x:300,y:154),control1:.init(x:309,y:205),control2:.init(x:314,y:154))
            path.closeSubpath()
        }
    }
}
