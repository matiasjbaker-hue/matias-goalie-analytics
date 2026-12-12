/* "GoalieIQ is becoming NETRIX" announcement bar.
   One script, every page: it puts the bar at the very top of <body>, tells
   the CSS how tall it is (--nx-h) so the absolutely positioned landing nav
   sits below it, and remembers if someone closed it. To take it down for
   good, delete the <script src="assets/netrix-banner.js"> tag from the pages. */
(function(){
  var KEY = "nx-banner-v1";
  var gone = false;
  try{ gone = localStorage.getItem(KEY) === "closed"; }catch(e){}
  if(gone){ return; }

  function build(){
    if(document.getElementById("nx-banner")){ return; }
    var bar = document.createElement("div");
    bar.id = "nx-banner";
    bar.setAttribute("role", "region");
    bar.setAttribute("aria-label", "Announcement: GoalieIQ is becoming NETRIX");
    bar.innerHTML =
      '<div class="nx-row">' +
        '<img class="nx-mark" src="assets/netrix-mark.png" alt="" width="46" height="22">' +
        '<span class="nx-soon">Coming soon</span>' +
        '<p class="nx-text"><strong>GoalieIQ is becoming NETRIX.</strong> <span class="nx-sub">Same film breakdowns, new name.</span></p>' +
        '<button type="button" class="nx-more" aria-expanded="false" aria-controls="nx-detail">Learn more <span aria-hidden="true" class="nx-chev">&#9662;</span></button>' +
        '<button type="button" class="nx-close" aria-label="Dismiss this announcement">&times;</button>' +
      '</div>' +
      '<div class="nx-detail" id="nx-detail" hidden>' +
        '<ul>' +
          '<li><b>What\'s changing</b><span>The name and the look. Every shot and every save gets a sharper, cleaner home.</span></li>' +
          '<li><b>What isn\'t</b><span>Your account, your games, your reports and your film all carry over.</span></li>' +
          '<li><b>What to do</b><span>Nothing. Keep uploading and we\'ll tell you the day it flips.</span></li>' +
        '</ul>' +
      '</div>';
    document.body.insertBefore(bar, document.body.firstChild);

    var more = bar.querySelector(".nx-more");
    var detail = bar.querySelector(".nx-detail");
    more.addEventListener("click", function(){
      var open = more.getAttribute("aria-expanded") !== "true";
      more.setAttribute("aria-expanded", open ? "true" : "false");
      detail.hidden = !open;
      bar.classList.toggle("is-open", open);
      size();
    });
    bar.querySelector(".nx-close").addEventListener("click", function(){
      try{ localStorage.setItem(KEY, "closed"); }catch(e){}
      bar.remove();
      document.documentElement.style.setProperty("--nx-h", "0px");
    });

    function size(){
      document.documentElement.style.setProperty("--nx-h", bar.offsetHeight + "px");
    }
    size();
    if(window.ResizeObserver){ new ResizeObserver(size).observe(bar); }
    else{ window.addEventListener("resize", size); }
  }

  if(document.body){ build(); }
  else{ document.addEventListener("DOMContentLoaded", build); }
})();
