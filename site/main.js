(function(){
  var C=window.HINDOLA||{};
  // Until a link is set in config.js the button says so instead of leading nowhere.
  function soon(a){a.textContent="Available soon";a.removeAttribute("href");a.setAttribute("aria-disabled","true");a.classList.add("soon")}
  document.querySelectorAll("[data-download]").forEach(function(a){C.DOWNLOAD_URL?a.href=C.DOWNLOAD_URL:soon(a)});
  document.querySelectorAll("[data-buy]").forEach(function(a){var u=(C.CHECKOUT_URLS||{})[a.dataset.buy];u&&C.SELLING&&C.DOWNLOAD_URL?a.href=u:soon(a)});
  document.querySelectorAll("[data-support]").forEach(function(a){a.href="mailto:"+C.SUPPORT_EMAIL;a.textContent=C.SUPPORT_EMAIL});
  var y=document.getElementById("year");if(y)y.textContent=new Date().getFullYear();

  // Feature drawings run only while on screen and while the tab is visible.
  var figs=document.querySelectorAll(".fa");
  if(figs.length&&"IntersectionObserver"in window&&!matchMedia("(prefers-reduced-motion: reduce)").matches){
    var seen=new Set();
    var sync=function(){figs.forEach(function(f){f.classList.toggle("run",seen.has(f)&&!document.hidden)})};
    var io=new IntersectionObserver(function(es){es.forEach(function(e){e.isIntersecting?seen.add(e.target):seen.delete(e.target)});sync()},{threshold:.5});
    figs.forEach(function(f){io.observe(f)});
    document.addEventListener("visibilitychange",sync);
  }

  var demo=document.getElementById("demo");if(!demo)return;
  var track=demo.querySelector(".track");
  var N=8,W=150,G=16,STEP=W+G,LOOP=N*STEP;
  var colors=["Mail","Sheet","Chat","Notes","Code","Docs","Web","Files"];
  for(var i=0;i<N;i++){var w=document.createElement("div");w.className="win";w.style.width=W+"px";w.innerHTML='<i></i><span class="dot"></span><b></b><b></b><b></b>';w.setAttribute("aria-hidden","true");track.appendChild(w)}
  var wins=track.children;
  var reduce=matchMedia("(prefers-reduced-motion: reduce)").matches;
  var pos=0,vel=0,drag=false,lastX=0,lastT=0,idle=0,target=null;
  function render(){
    var cw=demo.clientWidth,center=cw/2-W/2;
    for(var i=0;i<N;i++){
      var x=((i*STEP-pos)%LOOP+LOOP)%LOOP; // 0..LOOP
      if(x>LOOP-STEP*2)x-=LOOP; // allow cards on the left edge
      wins[i].style.transform="translateX("+x+"px)";
      wins[i].style.left="0px";
    }
    track.style.transform="translateX("+(center-0)+"px)";
  }
  function snapTarget(p){return Math.round(p/STEP)*STEP}
  var prev=performance.now();
  function frame(t){
    var dt=Math.min(.05,(t-prev)/1000);prev=t;
    if(!drag){
      if(Math.abs(vel)>20){pos+=vel*dt;vel*=Math.pow(.04,dt);target=null;idle=0}
      else{
        vel=0;
        if(target===null)target=snapTarget(pos);
        pos+=(target-pos)*Math.min(1,dt*10);
        idle+=dt;
        if(idle>1.6&&!reduce){target=snapTarget(pos)+STEP;idle=.6}
      }
    }
    render();requestAnimationFrame(frame);
  }
  function down(e){drag=true;lastX=e.clientX;lastT=performance.now();vel=0;demo.style.cursor="grabbing";demo.setPointerCapture(e.pointerId)}
  function move(e){if(!drag)return;var now=performance.now(),dx=e.clientX-lastX,d=Math.max(1,now-lastT);pos-=dx;vel=.6*vel+.4*(-dx/d*1000);lastX=e.clientX;lastT=now}
  function up(){drag=false;demo.style.cursor="";target=null;idle=0}
  demo.addEventListener("pointerdown",down);demo.addEventListener("pointermove",move);
  demo.addEventListener("pointerup",up);demo.addEventListener("pointercancel",up);
  demo.addEventListener("wheel",function(e){if(Math.abs(e.deltaX)>Math.abs(e.deltaY)){e.preventDefault();pos+=e.deltaX}},{passive:false});
  if(reduce){render();idle=-1e9;demo.setAttribute("title","Drag to scroll")}
  render();requestAnimationFrame(frame);
})();
