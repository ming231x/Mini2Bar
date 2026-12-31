import AppKit
let dst=URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=size*scale
        let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let context=NSGraphicsContext(bitmapImageRep:image)!
        NSGraphicsContext.current=context
        context.cgContext.scaleBy(x:Double(n)/1024,y:Double(n)/1024)
        let tile=NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:193,yRadius:193)
        NSGradient(starting:NSColor(srgbRed:0.05,green:0.16,blue:0.24,alpha:1),ending:NSColor(srgbRed:0.07,green:0.38,blue:0.4,alpha:1))!.draw(in:tile,angle:68)
        NSColor.white.setFill()
        NSBezierPath(roundedRect:NSRect(x:372,y:336,width:280,height:474),xRadius:140,yRadius:140).fill()
        NSColor(srgbRed:0.36,green:1,blue:0.78,alpha:1).setStroke()
        let a=NSBezierPath();a.lineWidth=52;a.lineCapStyle = .round
        a.move(to:NSPoint(x:272,y:487));a.line(to:NSPoint(x:272,y:470))
        a.appendArc(withCenter:NSPoint(x:512,y:470),radius:240,startAngle:180,endAngle:360)
        a.line(to:NSPoint(x:752,y:487));a.stroke()
        NSColor(srgbRed:0.06,green:0.25,blue:0.29,alpha:1).setStroke()
        for (i,height) in [50,150,90].enumerated() {
            let line=NSBezierPath();line.lineWidth=34;line.lineCapStyle = .round
            line.move(to:NSPoint(x:452+60*i,y:570-height/2));line.line(to:NSPoint(x:452+60*i,y:570+height/2));line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let file="icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png"
        try image.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(file))
    }
}
