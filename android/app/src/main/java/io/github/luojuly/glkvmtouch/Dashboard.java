package io.github.luojuly.glkvmtouch;

import android.app.Dialog;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.view.*;
import android.widget.*;
import java.util.*;
import static android.view.ViewGroup.LayoutParams.*;

/** Shared, scrollable console sheets with full-width touch targets. */
final class Dashboard {
    private final MainActivity host;
    private final Dialog dialog;
    private final LinearLayout stack;
    Dashboard(MainActivity host,String title){
        this.host=host;
        dialog=new Dialog(host);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        Window window=dialog.getWindow();
        window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        window.setDimAmount(.36f);
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        LinearLayout frame=new LinearLayout(host);
        frame.setOrientation(LinearLayout.VERTICAL);
        frame.setBackground(host.surface(host.card,22));
        frame.setPadding(host.dp(16),host.dp(10),host.dp(16),host.dp(16));
        LinearLayout header=new LinearLayout(host);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.addView(host.label(title,20,host.ink,true),new LinearLayout.LayoutParams(0,WRAP_CONTENT,1));
        Button close=host.button("×",host.sub,host.card,dialog::dismiss);
        close.setTextSize(23);
        close.setContentDescription("关闭");
        header.addView(close,host.dp(48),host.dp(48));
        frame.addView(header);
        ScrollView scroll=new ScrollView(host);
        scroll.setVerticalScrollBarEnabled(false);
        stack=new LinearLayout(host);
        stack.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(stack,MATCH_PARENT,WRAP_CONTENT);
        frame.addView(scroll,new LinearLayout.LayoutParams(MATCH_PARENT,WRAP_CONTENT,1));
        dialog.setContentView(frame);
        dialog.setCanceledOnTouchOutside(true);
    }
    void add(View v){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(MATCH_PARENT,WRAP_CONTENT);
        p.topMargin=host.dp(6);stack.addView(v,p);
    }
    void note(String text){add(host.label(text,13,host.sub,false));}
    void group(String title){
        TextView label=host.label(title,13,host.sub,true);
        label.setPadding(host.dp(4),host.dp(8),0,host.dp(2));add(label);
    }
    void action(String label,Runnable runnable){
        Button b=host.button(label,host.ink,host.paper,()->{dialog.dismiss();runnable.run();});
        b.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
        b.setPadding(host.dp(14),host.dp(8),host.dp(14),host.dp(8));
        add(b);
    }
    void show(){
        if(host.isDestroyed()||host.isFinishing())return;
        dialog.show();
        int width=host.getWindow().getDecorView().getWidth();
        dialog.getWindow().setLayout(Math.min(host.dp(460),Math.max(host.dp(200),width-host.dp(32))),WRAP_CONTENT);
    }
    void plot(String name,String unit,List<Double> data,int color){
        TextView caption=host.label(name,13,host.sub,true);add(caption);
        View plot=new View(host){
            private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
            @Override protected void onDraw(Canvas c){
                postInvalidateDelayed(1000);
                double max=Double.NaN,last=data.isEmpty()?Double.NaN:data.get(data.size()-1);
                for(double d:data)if(Double.isFinite(d)&&d>=0)max=Double.isNaN(max)?d:Math.max(max,d);
                double ceiling=Math.max(1,max);
                String current=name+"    "+(Double.isFinite(last)?value(last)+" "+unit:"—")+
                        (Double.isNaN(max)?"    暂无采样":"    峰值 "+value(max));
                if(!current.contentEquals(caption.getText()))caption.post(()->caption.setText(current));
                int pad=host.dp(10),w=getWidth()-pad*2,h=getHeight()-pad*2;
                paint.setStrokeWidth(host.dp(1));paint.setColor(host.sub);paint.setAlpha(60);
                for(int i=0;i<3;i++)c.drawLine(pad,pad+h*i/2f,pad+w,pad+h*i/2f,paint);
                paint.setStrokeWidth(host.dp(2));paint.setColor(color);
                float lastX=-1,lastY=0;
                for(int i=0;i<data.size();i++){
                    double value=data.get(i);
                    if(!Double.isFinite(value)||value<0){lastX=-1;continue;}
                    float x=pad+w*(60-data.size()+i)/59f,y=pad+h*(float)(1-value/ceiling);
                    if(lastX>=0)c.drawLine(lastX,lastY,x,y,paint);
                    c.drawCircle(x,y,host.dp(1.5f),paint);
                    lastX=x;lastY=y;
                }
            }
            private String value(double d){
                return "%".equals(unit)?String.format(Locale.ROOT,"%.1f",d):Long.toString(Math.round(d));
            }
        };
        plot.setMinimumHeight(host.dp(90));plot.setBackground(host.surface(host.paper,12));add(plot);
    }
}
